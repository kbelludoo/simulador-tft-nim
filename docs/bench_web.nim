## Benchmark web da julgadora ternaria 512 e simulador completo (Nim -> JavaScript).
## Reusa src/tft_types.nim, src/tft_judge.nim e src/tft_engine.nim sem altera-los.

import std/[jsffi, json, math, tables, strutils]
import ../src/[tft_types, tft_judge, tft_engine]

type
  WebTernaryModel = object
    loaded: bool
    entrada: int
    oculto: int
    fileBytes: int
    b1: seq[float32]
    b2: array[2, float32]
    w1T: seq[float32]   ## [entrada * oculto] pre-escalado
    w2Ef0: seq[float32] ## [oculto] pre-escalado
    vocab: Table[string, int]
    idxLevel: array[0..MaxLevel, int]
    idxNumUnits: int
    idxNumStars: int
    idxNumItems: int
    idxNumCarry3: int
    idxNumLevel: int
    idxComp: array[NumComponents, int]
    idxUnit: array[NumUnits, array[1..3, int]]
    idxTraitQ: array[NumTraits, int]
    idxTraitTier: array[NumTraits, array[1..3, int]]
    accBuf: seq[float32]
    featIdx: seq[int]
    featVal: seq[float32]

var gWeb: WebTernaryModel

proc perfNow(): float64 {.importjs: "performance.now()".}
proc byteAt(arr: JsObject, idx: int): int {.importjs: "#[#]".}
proc arrLen(arr: JsObject): int {.importjs: "#.length".}

proc lookupOrNeg1(vocab: Table[string, int], key: string): int {.inline.} =
  if vocab.hasKey(key): vocab[key] else: -1

proc initWeightsImpl(headerStr: string, binBytes: JsObject, totalBytes: int): string =
  let hj = parseJson(headerStr)
  let formato = hj.getOrDefault("formato").getStr()
  if formato != "julgadora-ternaria-tft-v1":
    raise newException(ValueError, "Formato nao suportado: " & formato)

  let d = hj["entrada"].getInt()
  let h = hj["oculto"].getInt()

  var escala1 = newSeq[float32](h)
  gWeb.b1 = newSeq[float32](h)
  for i in 0..<h:
    escala1[i] = hj["escala1"][i].getFloat().float32
    gWeb.b1[i] = hj["b1"][i].getFloat().float32
  let escala2_0 = hj["escala2"][0].getFloat().float32
  gWeb.b2[0] = hj["b2"][0].getFloat().float32
  gWeb.b2[1] = hj["b2"][1].getFloat().float32

  gWeb.vocab = initTable[string, int]()
  let vocabArr = hj["vocabulario"]
  for i in 0..<vocabArr.len:
    gWeb.vocab[vocabArr[i].getStr()] = i

  let totalW1 = h * d
  let totalTrits = totalW1 + 2 * h
  let binLen = arrLen(binBytes)
  let expectedBytes = (totalTrits + 4) div 5
  if binLen != expectedBytes:
    raise newException(ValueError, "Tamanho binario incompativel: " & $binLen & " vs " & $expectedBytes)

  gWeb.entrada = d
  gWeb.oculto = h
  gWeb.fileBytes = totalBytes
  gWeb.w1T = newSeq[float32](d * h)
  gWeb.w2Ef0 = newSeq[float32](h)

  var tritIdx = 0
  for bi in 0..<binLen:
    var b = byteAt(binBytes, bi)
    for _ in 0..4:
      if tritIdx >= totalTrits:
        break
      let t = b mod 3
      b = b div 3
      let v = float32(t - 1)
      if tritIdx < totalW1:
        let linha = tritIdx div d
        let col = tritIdx mod d
        gWeb.w1T[col * h + linha] = v * escala1[linha]
      elif tritIdx - totalW1 < h:
        let linha = tritIdx - totalW1
        gWeb.w2Ef0[linha] = v * escala2_0
      inc tritIdx

  for lv in 0..MaxLevel:
    gWeb.idxLevel[lv] = lookupOrNeg1(gWeb.vocab, "L:" & $lv)
  gWeb.idxNumUnits = lookupOrNeg1(gWeb.vocab, "N:unidades")
  gWeb.idxNumStars = lookupOrNeg1(gWeb.vocab, "N:estrelas")
  gWeb.idxNumItems = lookupOrNeg1(gWeb.vocab, "N:itens")
  gWeb.idxNumCarry3 = lookupOrNeg1(gWeb.vocab, "N:carry3")
  gWeb.idxNumLevel = lookupOrNeg1(gWeb.vocab, "N:nivel")
  for c in 0..<NumComponents:
    gWeb.idxComp[c] = lookupOrNeg1(gWeb.vocab, "I:" & ComponentCatalog[c])
  for u in 0..<NumUnits:
    let cid = UnitCatalog[u].characterId
    for s in 1..3:
      gWeb.idxUnit[u][s] = lookupOrNeg1(gWeb.vocab, "U:" & cid & ":" & $s)
  for t in 0..<NumTraits:
    let tn = TraitCatalog[t].name
    gWeb.idxTraitQ[t] = lookupOrNeg1(gWeb.vocab, "TQ:" & tn)
    for tier in 1..3:
      gWeb.idxTraitTier[t][tier] = lookupOrNeg1(gWeb.vocab, "T:" & tn & ":" & $tier)

  gWeb.accBuf = newSeq[float32](h)
  gWeb.featIdx = newSeqOfCap[int](64)
  gWeb.featVal = newSeqOfCap[float32](64)
  gWeb.loaded = true

  $(%*{
    "ok": true,
    "formato": formato,
    "entrada": d,
    "oculto": h,
    "bytes": totalBytes,
    "vocab": vocabArr.len
  })

proc addFeat(idx: int, val: float32) {.inline.} =
  if idx >= 0 and idx < gWeb.entrada:
    gWeb.featIdx.add(idx)
    gWeb.featVal.add(val)

proc extrairFeatures(board: Board) =
  gWeb.featIdx.setLen(0)
  gWeb.featVal.setLen(0)

  let lv = clamp(board.level, 0, MaxLevel)
  addFeat(gWeb.idxLevel[lv], 1.0'f32)

  var compCounts: array[NumComponents, int]
  var seenUnit: array[NumUnits, bool]
  var traitCounts: array[NumTraits, int]
  var nUnidades = 0
  var somaEstrelas = 0
  var totalItens = 0
  var carries = 0

  for u in board.units:
    if u.unitId < 0 or u.unitId >= NumUnits:
      continue
    let star = clamp(u.star, 1, 3)
    inc nUnidades
    somaEstrelas += star
    addFeat(gWeb.idxUnit[u.unitId][star], 1.0'f32)

    if not seenUnit[u.unitId]:
      seenUnit[u.unitId] = true
      let trs = UnitCatalog[u.unitId].traits
      inc traitCounts[trs[0]]
      inc traitCounts[trs[1]]

    for k in 0..<u.compCount:
      let c = u.components[k]
      if c >= 0 and c < NumComponents:
        inc compCounts[c]
    totalItens += u.compCount
    if u.compCount >= 3:
      inc carries

  for c in 0..<NumComponents:
    if compCounts[c] > 0:
      addFeat(gWeb.idxComp[c], compCounts[c].float32)

  for t in 0..<NumTraits:
    let n = traitCounts[t]
    if n <= 0:
      continue
    addFeat(gWeb.idxTraitQ[t], min(n.float32 / 6.0'f32, 1.0'f32))
    let td = TraitCatalog[t]
    var tierCur = 0
    for b in 0..<td.bpCount:
      if n >= td.breakpoints[b]:
        tierCur = b + 1
    if tierCur >= 1 and tierCur <= 3:
      addFeat(gWeb.idxTraitTier[t][tierCur], 1.0'f32)

  addFeat(gWeb.idxNumUnits, nUnidades.float32 / 10.0'f32)
  addFeat(gWeb.idxNumStars, somaEstrelas.float32 / 24.0'f32)
  addFeat(gWeb.idxNumItems, totalItens.float32 / 18.0'f32)
  addFeat(gWeb.idxNumCarry3, carries.float32 / 3.0'f32)
  addFeat(gWeb.idxNumLevel, board.level.float32 / 10.0'f32)

proc forcaTernariaWeb*(board: Board): float64 {.nimcall.} =
  extrairFeatures(board)
  let h = gWeb.oculto
  let nFeat = gWeb.featIdx.len

  for linha in 0..<h:
    gWeb.accBuf[linha] = gWeb.b1[linha]

  for k in 0..<nFeat:
    let v = gWeb.featVal[k]
    let base = gWeb.featIdx[k] * h
    for linha in 0..<h:
      gWeb.accBuf[linha] += gWeb.w1T[base + linha] * v

  var total = gWeb.b2[0]
  for linha in 0..<h:
    total += gWeb.w2Ef0[linha] * tanh(gWeb.accBuf[linha].float64).float32
  total.float64

proc makeSampleBoards(): array[8, Board] =
  for b in 0..7:
    let lv = 5 + (b mod 5) # niveis 5..9
    var units: seq[UnitInstance] = @[]
    for j in 0..<lv:
      let uid = (b * 11 + j * 7) mod NumUnits
      let star = if j == 0 and b >= 4: 3 elif j < (lv div 2): 2 else: 1
      let cc = if j == 0: 3 elif j == 1: 2 elif j == 2: 1 else: 0
      var comps = [-1, -1, -1]
      for c in 0..<cc:
        comps[c] = (b + j + c) mod NumComponents
      units.add(UnitInstance(unitId: uid, star: star, components: comps, compCount: cc))
    result[b] = Board(level: lv, units: units)

proc placementsValid(res: MatchResult): bool =
  var seen: array[1..NumPlayers, bool]
  for i in 0..<NumPlayers:
    let pl = res.players[i].placement
    if pl < 1 or pl > NumPlayers or seen[pl]:
      return false
    seen[pl] = true
  true

proc tftInitWeights*(headerCstr: cstring, binBytes: JsObject, totalBytes: int): cstring {.exportc.} =
  initWeightsImpl($headerCstr, binBytes, totalBytes).cstring

proc tftBenchJudge*(n: int): cstring {.exportc.} =
  if not gWeb.loaded:
    return cstring($(%*{"ok": false, "erro": "Pesos nao carregados"}))
  let boards = makeSampleBoards()
  var sink = 0.0
  # Warm-up
  for i in 0..<200:
    sink += forcaTernariaWeb(boards[i and 7])
  sink = 0.0

  let t0 = perfNow()
  for i in 0..<n:
    sink += forcaTernariaWeb(boards[i and 7])
  let elapsedMs = max(perfNow() - t0, 0.001)
  let avalPorSeg = (n.float64 / elapsedMs) * 1000.0
  let usPorAval = (elapsedMs * 1000.0) / n.float64

  cstring($(%*{
    "ok": true,
    "avaliacoes": n,
    "tempoMs": elapsedMs,
    "avalPorSeg": avalPorSeg,
    "usPorAval": usPorAval,
    "checksum": sink,
    "entrada": gWeb.entrada,
    "oculto": gWeb.oculto
  }))

proc tftBenchSim*(nPartidas: int, semente: int): cstring {.exportc.} =
  if not gWeb.loaded:
    return cstring($(%*{"ok": false, "erro": "Pesos nao carregados"}))
  let t0 = perfNow()
  var validas = 0
  var totalRodadas = 0
  let seedU64 = uint64(max(semente, 1))
  for idx in 1..nPartidas:
    let res = simulateMatch(seedU64, idx, forcaTernariaWeb)
    if placementsValid(res):
      inc validas
    totalRodadas += res.rounds
  let elapsedMs = max(perfNow() - t0, 0.001)
  let partidasPorMin = (nPartidas.float64 / (elapsedMs / 1000.0)) * 60.0
  cstring($(%*{
    "ok": true,
    "partidas": nPartidas,
    "validas": validas,
    "tempoMs": elapsedMs,
    "partidasPorMin": partidasPorMin,
    "mediaRodadas": totalRodadas.float64 / nPartidas.float64
  }))
