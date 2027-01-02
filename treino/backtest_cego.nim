## Backtest em cache de avaliacao separado (cronologia requer manifesto).
## Descarta IDs repetidos contra o cache antigo e novo; isso nao prova
## cronologia nem corpus de treino de cada modelo sem manifesto.

import std/[algorithm, json, math, os, sets, streams, strformat, strutils, tables, times]

type
  UnitAttr = object
    cost: int
    hp: float32
    damage: float32
    armor: float32
    magicResist: float32
    attackSpeed: float32
    range: float32

  TernaryModel = object
    entrada: int
    oculto: int
    escala1: seq[float32]
    escala2: array[2, float32]
    b1: seq[float32]
    b2: array[2, float32]
    w1T: seq[int8] # [entrada * oculto]
    w2Ef0: seq[float32]
    w2Ef1: seq[float32]
    vocab: Table[string, int]

  BacktestBoard = object
    placement: int
    nivel: int
    baseline: float64
    idx: seq[int]
    val: seq[float32]

  BacktestLobby = object
    matchId: string
    region: string
    boards: array[8, BacktestBoard]

  Metricas = object
    paresAcerto: float64
    paresMesmoNivel: float64
    nPares: int
    nParesMesmoNivel: int
    nParesEmpatados: int
    nParesMesmoNivelEmpatados: int
    aucTop4: float64
    maeColocacao: float64

proc carregarAtributos(path: string): Table[string, UnitAttr] =
  let root = parseJson(readFile(path))
  result = initTable[string, UnitAttr]()
  for u in root["units"]:
    let cid = u["character_id"].getStr()
    result[cid] = UnitAttr(
      cost: u["cost"].getInt(),
      hp: u["hp"].getFloat().float32,
      damage: u["damage"].getFloat().float32,
      armor: u["armor"].getFloat().float32,
      magicResist: u["magicResist"].getFloat().float32,
      attackSpeed: u["attackSpeed"].getFloat().float32,
      range: u["range"].getFloat().float32
    )

proc carregarModelo(caminho: string): TernaryModel =
  let raw = readFile(caminho)
  let nlPos = raw.find('\n')
  if nlPos <= 0:
    quit("Pesos invalidos (sem JSON): " & caminho)
  let hdr = parseJson(raw[0..<nlPos])
  let d = hdr["entrada"].getInt()
  let h = hdr["oculto"].getInt()
  result.entrada = d
  result.oculto = h
  result.escala1 = newSeq[float32](h)
  result.b1 = newSeq[float32](h)
  for i in 0..<h:
    result.escala1[i] = hdr["escala1"][i].getFloat().float32
    result.b1[i] = hdr["b1"][i].getFloat().float32
  for s in 0..1:
    result.escala2[s] = hdr["escala2"][s].getFloat().float32
    result.b2[s] = hdr["b2"][s].getFloat().float32
  result.vocab = initTable[string, int]()
  let va = hdr["vocabulario"]
  for i in 0..<va.len:
    result.vocab[va[i].getStr()] = i

  let totalW1 = h * d
  let totalW2 = 2 * h
  let totalTrits = totalW1 + totalW2
  let binStart = nlPos + 1
  let binLen = raw.len - binStart
  result.w1T = newSeq[int8](d * h)
  result.w2Ef0 = newSeq[float32](h)
  result.w2Ef1 = newSeq[float32](h)

  var tritIdx = 0
  for bIdx in 0..<binLen:
    var b = ord(raw[binStart + bIdx])
    for _ in 0..4:
      if tritIdx >= totalTrits: break
      let t = b mod 3
      b = b div 3
      let v = int8(t - 1)
      if tritIdx < totalW1:
        let linha = tritIdx div d
        let col = tritIdx mod d
        result.w1T[col * h + linha] = v
      else:
        let rem = tritIdx - totalW1
        if rem < h:
          result.w2Ef0[rem] = v.float32 * result.escala2[0]
        else:
          result.w2Ef1[rem - h] = v.float32 * result.escala2[1]
      inc tritIdx

proc fastTanh(x: float32): float32 {.inline.} =
  let xc = clamp(x, -3.0'f32, 3.0'f32)
  let x2 = xc * xc
  xc * (27.0'f32 + x2) / (27.0'f32 + 9.0'f32 * x2)

proc evalModel(m: TernaryModel, b: BacktestBoard, remap: seq[int], acc: var seq[float32]): tuple[s0, s1: float64] =
  let h = m.oculto
  zeroMem(addr acc[0], h * 4)
  for k in 0..<b.idx.len:
    let col = remap[b.idx[k]]
    if col < 0: continue
    let v = b.val[k]
    let base = col * h
    for i in 0..<h:
      acc[i] += m.w1T[base + i].float32 * v
  var tot0 = m.b2[0]
  var tot1 = m.b2[1]
  for i in 0..<h:
    let a = fastTanh(m.b1[i] + m.escala1[i] * acc[i])
    tot0 += m.w2Ef0[i] * a
    tot1 += m.w2Ef1[i] * a
  (tot0.float64, tot1.float64)

proc lerMatchIds(cachePath: string): HashSet[string] =
  result = initHashSet[string]()
  var fs = newFileStream(cachePath, fmRead)
  if fs == nil: quit("Erro ao abrir cache antigo: " & cachePath)
  defer: fs.close()
  var magic = newString(8)
  if fs.readData(addr magic[0], 8) != 8 or magic != "TFTCS1\0\0":
    quit("Cache antigo invalido: " & cachePath)
  let nFeat = fs.readInt32().int
  let nMatch = fs.readInt32().int
  discard fs.readInt32()
  for _ in 0..<nFeat:
    let sl = fs.readInt32().int
    fs.setPosition(fs.getPosition() + sl)
  for _ in 0..<nMatch:
    let ml = fs.readInt32().int
    var mid = newString(ml)
    if ml > 0: discard fs.readData(addr mid[0], ml)
    if mid.len == 0 or mid != mid.strip():
      raise newException(ValueError, "Cache antigo possui match_id vazio/invalido")
    result.incl(mid)
    for _ in 0..7:
      fs.setPosition(fs.getPosition() + 16) # pl, nv, se, ti
      let fl = fs.readInt32().int
      fs.setPosition(fs.getPosition() + fl * 8) # idx32 + val32

proc detectRegion(matchId: string): string =
  let u = matchId.toUpperAscii()
  if u.startsWith("BR1_"): "BR"
  elif u.startsWith("EUW1_") or u.startsWith("EUN1_"): "EU"
  elif u.startsWith("KR_"): "KR"
  elif u.startsWith("SG2_") or u.startsWith("PH2_") or u.startsWith("VN2_") or u.startsWith("TH2_") or u.startsWith("TW2_"): "SEA"
  else: "OUTRA"

proc carregarNovas(cachePath: string, seenOld: HashSet[string], statsMap: Table[string, UnitAttr]):
    tuple[lobbies: seq[BacktestLobby], vocab: seq[string], overlap: int, invalidId: int, otherSet: int, puladas: int] =
  var fs = newFileStream(cachePath, fmRead)
  if fs == nil: quit("Erro ao abrir cache novo: " & cachePath)
  defer: fs.close()
  var magic = newString(8)
  if fs.readData(addr magic[0], 8) != 8 or magic != "TFTCS1\0\0":
    quit("Cache novo invalido: " & cachePath)
  let nFeat = fs.readInt32().int
  let nMatch = fs.readInt32().int
  let puladas = fs.readInt32().int
  result.puladas = puladas

  var origVocab = newSeq[string](nFeat)
  var isSet19Feat = newSeq[bool](nFeat)
  var isUnitFeat = newSeq[bool](nFeat)
  var unitStar = newSeq[int](nFeat)
  var unitHasAttr = newSeq[bool](nFeat)
  var unitAttr = newSeq[UnitAttr](nFeat)

  for i in 0..<nFeat:
    let sl = fs.readInt32().int
    var s = newString(sl)
    if sl > 0: discard fs.readData(addr s[0], sl)
    origVocab[i] = s
    if s.startsWith("U:"):
      isUnitFeat[i] = true
      isSet19Feat[i] = s.startsWith("U:DA_") and ("19" in s)
      let parts = s.split(':')
      if parts.len >= 3:
        let cid = parts[1..^2].join(":")
        if statsMap.hasKey(cid):
          unitHasAttr[i] = true
          unitStar[i] = clamp(parseInt(parts[^1]), 1, 3)
          unitAttr[i] = statsMap[cid]
    else:
      isSet19Feat[i] = true

  # Anexa 12 features P:* ao vocabulario (sempre presentes para quem tiver P:* no .bin)
  const patchNames: array[12, string] = [
    "P:hp_total", "P:ad_total", "P:dps_total", "P:ehp_total",
    "P:custo_total", "P:custo_medio", "P:custo4_2s", "P:custo5_2s",
    "P:frontline", "P:backline", "P:max_hp_unit", "P:max_dps_unit"
  ]
  result.vocab = origVocab
  var pIdx: array[12, int]
  for j in 0..11:
    pIdx[j] = result.vocab.len
    result.vocab.add(patchNames[j])

  var seenNew = initHashSet[string]()
  for _ in 0..<nMatch:
    let ml = fs.readInt32().int
    var mid = newString(ml)
    if ml > 0: discard fs.readData(addr mid[0], ml)
    var lob: BacktestLobby
    lob.matchId = mid
    lob.region = detectRegion(mid)
    var validSet = true
    for bi in 0..7:
      let pl = fs.readInt32().int
      let nv = fs.readInt32().int
      let se = fs.readInt32().int
      let ti = fs.readInt32().int
      let fl = fs.readInt32().int
      var idx32 = newSeq[int32](fl)
      var val = newSeq[float32](fl)
      if fl > 0:
        discard fs.readData(addr idx32[0], fl * 4)
        discard fs.readData(addr val[0], fl * 4)
      var idx = newSeq[int](fl)
      var hpTotal, adTotal, dpsTotal, ehpTotal, custoTotal, custoSoma = 0.0'f32
      var custo4_2s, custo5_2s, frontline, backline, maxHpUnit, maxDpsUnit = 0.0'f32
      var nUnits = 0
      for k in 0..<fl:
        let fi = idx32[k].int
        idx[k] = fi
        if isUnitFeat[fi] and not isSet19Feat[fi]:
          validSet = false
        if unitHasAttr[fi]:
          let a = unitAttr[fi]
          let star = unitStar[fi]
          let hpMult = if star == 1: 1.0'f32 elif star == 2: 1.8'f32 else: 3.24'f32
          let adMult = if star == 1: 1.0'f32 elif star == 2: 1.5'f32 else: 2.25'f32
          let costMult = if star == 1: 1.0'f32 elif star == 2: 3.0'f32 else: 9.0'f32
          let hp = a.hp * hpMult
          let ad = a.damage * adMult
          let dps = ad * a.attackSpeed
          let ehp = hp * (1.0'f32 + (a.armor + a.magicResist) / 200.0'f32)
          hpTotal += hp; adTotal += ad; dpsTotal += dps; ehpTotal += ehp
          custoTotal += a.cost.float32 * costMult
          custoSoma += a.cost.float32
          inc nUnits
          if a.cost == 4 and star >= 2: custo4_2s += 1.0'f32
          if a.cost == 5 and star >= 2: custo5_2s += 1.0'f32
          if a.range <= 2.0'f32: frontline += 1.0'f32 else: backline += 1.0'f32
          if hp > maxHpUnit: maxHpUnit = hp
          if dps > maxDpsUnit: maxDpsUnit = dps
      let custoMedio = if nUnits > 0: (custoSoma / nUnits.float32) / 5.0'f32 else: 0.0'f32
      let pVals: array[12, float32] = [
        hpTotal / 15000.0'f32, adTotal / 1000.0'f32, dpsTotal / 1000.0'f32, ehpTotal / 20000.0'f32,
        custoTotal / 80.0'f32, custoMedio, custo4_2s / 4.0'f32, custo5_2s / 4.0'f32,
        frontline / 10.0'f32, backline / 10.0'f32, maxHpUnit / 4000.0'f32, maxDpsUnit / 250.0'f32
      ]
      for j in 0..11:
        if pVals[j] != 0.0'f32:
          idx.add(pIdx[j])
          val.add(pVals[j])
      lob.boards[bi] = BacktestBoard(
        placement: pl,
        nivel: nv,
        baseline: se.float64 + 0.5 * ti.float64 + nv.float64,
        idx: idx,
        val: val
      )
    if mid.len == 0 or mid != mid.strip():
      inc result.invalidId
    elif mid in seenOld or mid in seenNew:
      inc result.overlap
    elif not validSet:
      inc result.otherSet
    else:
      seenNew.incl(mid)
      result.lobbies.add(lob)

proc avaliar(s0, s1: seq[array[8, float64]], lobbies: seq[BacktestLobby], filterRegion = ""): Metricas =
  var acertos, pares, acertosNv, paresNv, somaMae, nBoards = 0.0
  var aucPairs = newSeqOfCap[(float64, int)](lobbies.len * 8)
  for li, lob in lobbies:
    if filterRegion.len > 0 and lob.region != filterRegion:
      continue
    var order: array[8, int] = [0, 1, 2, 3, 4, 5, 6, 7]
    for i in 0..6:
      for j in (i + 1)..7:
        if s0[li][order[j]] > s0[li][order[i]]:
          swap(order[i], order[j])
    # Equal predictions do not determine a ranking. Report the expected
    # absolute placement error over every tied position, not slot order.
    var first = 0
    while first < 8:
      var last = first + 1
      while last < 8 and s0[li][order[last]] == s0[li][order[first]]:
        inc last
      for pos in first..<last:
        let bi = order[pos]
        for rank in first..<last:
          somaMae += abs((rank + 1).float64 - lob.boards[bi].placement.float64) /
                     (last - first).float64
        nBoards += 1.0
        aucPairs.add((s1[li][bi], if lob.boards[bi].placement <= 4: 1 else: 0))
      first = last
    for i in 0..6:
      for j in (i + 1)..7:
        if lob.boards[i].placement == lob.boards[j].placement: continue
        let realAWon = lob.boards[i].placement < lob.boards[j].placement
        let tied = s0[li][i] == s0[li][j]
        let predAWon = s0[li][i] > s0[li][j]
        let credit = if tied: 0.5
                     elif predAWon == realAWon: 1.0 else: 0.0
        pares += 1.0
        acertos += credit
        if tied: inc result.nParesEmpatados
        if lob.boards[i].nivel == lob.boards[j].nivel:
          paresNv += 1.0
          acertosNv += credit
          if tied: inc result.nParesMesmoNivelEmpatados
  result.nPares = pares.int
  result.nParesMesmoNivel = paresNv.int
  result.paresAcerto = if pares > 0: acertos / pares else: 0.0
  result.paresMesmoNivel = if paresNv > 0: acertosNv / paresNv else: 0.0
  result.maeColocacao = if nBoards > 0: somaMae / nBoards else: 0.0
  # AUC exato O(N log N)
  aucPairs.sort(proc(a, b: (float64, int)): int = cmp(a[0], b[0]))
  var rankSumPos = 0.0
  var nPos = 0.0
  var nNeg = 0.0
  var idx = 0
  while idx < aucPairs.len:
    var j = idx
    while j < aucPairs.len and aucPairs[j][0] == aucPairs[idx][0]:
      inc j
    let avgRank = 0.5 * ((idx + 1).float64 + j.float64)
    for k in idx..<j:
      if aucPairs[k][1] == 1:
        rankSumPos += avgRank
        nPos += 1.0
      else:
        nNeg += 1.0
    idx = j
  result.aucTop4 = if nPos > 0 and nNeg > 0: (rankSumPos - nPos * (nPos + 1.0) * 0.5) / (nPos * nNeg) else: 0.5

proc evalEnsemble(paths: seq[string], vocab: seq[string], lobbies: seq[BacktestLobby]): tuple[s0, s1: seq[array[8, float64]]] =
  result.s0 = newSeq[array[8, float64]](lobbies.len)
  result.s1 = newSeq[array[8, float64]](lobbies.len)
  for p in paths:
    let m = carregarModelo(p)
    var remap = newSeq[int](vocab.len)
    for i, name in vocab:
      remap[i] = if m.vocab.hasKey(name): m.vocab[name] else: -1
    var acc = newSeq[float32](m.oculto)
    for li in 0..<lobbies.len:
      for bi in 0..7:
        let (v0, v1) = evalModel(m, lobbies[li].boards[bi], remap, acc)
        result.s0[li][bi] += v0
        result.s1[li][bi] += v1
  let inv = 1.0 / paths.len.float64
  for li in 0..<lobbies.len:
    for bi in 0..7:
      result.s0[li][bi] *= inv
      result.s1[li][bi] *= inv

proc main() =
  let t0 = epochTime()
  let oldCache = "trabalho/dataset_234k.bin"
  let newCache = "trabalho/backtest_novas.bin"
  let attrPath = "dados/atributos_set_real.json"

  echo "Lendo match_ids do treino/teste antigo..."
  let seenOld = lerMatchIds(oldCache)
  echo &"  match_ids antigos carregados: {seenOld.len}"

  let statsMap = carregarAtributos(attrPath)
  echo "Lendo partidas novas (backtest_novas.bin)..."
  let loaded = carregarNovas(newCache, seenOld, statsMap)
  let lobbies = loaded.lobbies
  echo &"Partidas com IDs distintos do cache antigo (DA_*19): {lobbies.len} | overlap descartado: {loaded.overlap} | IDs invalidos: {loaded.invalidId} | outros sets: {loaded.otherSet} | puladas tar: {loaded.puladas}"
  if lobbies.len == 0:
    quit("Nenhuma partida inedita encontrada!")

  # Baseline
  var baseS0 = newSeq[array[8, float64]](lobbies.len)
  for li, lob in lobbies:
    for bi in 0..7: baseS0[li][bi] = lob.boards[bi].baseline
  let mBase = avaliar(baseS0, baseS0, lobbies)
  echo &"Pares totais: {mBase.nPares} | Pares mesmo nivel: {mBase.nParesMesmoNivel}"
  echo ""
  echo "=== RESULTADO GLOBAL (BACKTEST COM IDs DISTINTOS DO CACHE ANTIGO) ==="
  echo "Empate de score: meio ponto; MAE: expectativa uniforme nas colocacoes empatadas; AUC com rank medio."
  echo "Modelo                       | Geral % | Mesmo Nivel % | AUC top4 | MAE   | Empates"
  echo "-----------------------------+---------+---------------+----------+-------+--------"
  echo &"{\"Baseline simples\":<28} | {mBase.paresAcerto*100:>6.2f}% | {mBase.paresMesmoNivel*100:>12.2f}% | {mBase.aucTop4:>8.4f} | {mBase.maeColocacao:>5.3f} | {mBase.nParesEmpatados:>7}"

  type ModelSpec = tuple[label: string, paths: seq[string]]
  var specs: seq[ModelSpec] = @[
    ("Single 2048 (sem P:*)", @["trabalho/pesos_234k/pesos_ternario_2048.bin"]),
    ("Single 4096 (sem P:*)", @["trabalho/pesos_234k/pesos_ternario_4096.bin"]),
    ("Single 512 (P:*)", @["pesos/pesos_ternario_512.bin"]),
    ("Ensemble 4x512 (P:*)", @[
      "trabalho/pesos_234k_patch/pesos_ternario_512_s1.bin",
      "trabalho/pesos_234k_patch/pesos_ternario_512_s2.bin",
      "trabalho/pesos_234k_patch/pesos_ternario_512_s3.bin",
      "trabalho/pesos_234k_patch/pesos_ternario_512_s4.bin"
    ]),
    ("Ensemble 4x2048 (P:*)", @[
      "trabalho/pesos_234k_patch/pesos_ternario_2048_s1.bin",
      "trabalho/pesos_234k_patch/pesos_ternario_2048_s2.bin",
      "trabalho/pesos_234k_patch/pesos_ternario_2048_s3.bin",
      "trabalho/pesos_234k_patch/pesos_ternario_2048_s4.bin"
    ])
  ]

  var champS0, champS1: seq[array[8, float64]]
  var champOk = false

  for sp in specs:
    var allOk = true
    for p in sp.paths:
      if not fileExists(p): allOk = false
    if not allOk: continue
    let res = evalEnsemble(sp.paths, loaded.vocab, lobbies)
    let m = avaliar(res.s0, res.s1, lobbies)
    echo &"{sp.label:<28} | {m.paresAcerto*100:>6.2f}% | {m.paresMesmoNivel*100:>12.2f}% | {m.aucTop4:>8.4f} | {m.maeColocacao:>5.3f} | {m.nParesEmpatados:>7}"
    if sp.label == "Ensemble 4x2048 (P:*)":
      champS0 = res.s0
      champS1 = res.s1
      champOk = true

  if champOk:
    echo ""
    echo "=== QUEBRA POR REGIAO (Ensemble 4x2048 P:* vs Baseline) ==="
    echo "Regiao | Partidas | Base Geral | 4x2048 Geral | Base Nivel | 4x2048 Nivel | 4x2048 AUC | 4x2048 MAE"
    echo "-------+----------+------------+--------------+------------+--------------+------------+-----------"
    for reg in ["BR", "EU", "KR", "SEA"]:
      var cnt = 0
      for lob in lobbies:
        if lob.region == reg: inc cnt
      if cnt == 0: continue
      let mb = avaliar(baseS0, baseS0, lobbies, reg)
      let mc = avaliar(champS0, champS1, lobbies, reg)
      echo &"{reg:<6} | {cnt:>8} | {mb.paresAcerto*100:>9.2f}% | {mc.paresAcerto*100:>11.2f}% | {mb.paresMesmoNivel*100:>9.2f}% | {mc.paresMesmoNivel*100:>11.2f}% | {mc.aucTop4:>10.4f} | {mc.maeColocacao:>10.3f}"

  echo ""
  echo &"Tempo total backtest: {epochTime() - t0:.2f}s"

when isMainModule and not defined(backtestTestInclude):
  main()
