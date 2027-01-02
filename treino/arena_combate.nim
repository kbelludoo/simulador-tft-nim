## Validacao independente (nao-circular) via motor de combate mecanico:
##   Check A: Fidelidade do motor mecanico em 1.000 lobbies reais (28.000 pares)
##            do split de teste de trabalho\dataset_234k.bin (seed=42).
##   Check B: Arena nao-circular de 400 partidas (cmMechanical) com 8 assentos:
##            2x Ensemble 4x2048 | 2x Ensemble 4x512 | 2x Single 512 | 2x Regra Fixa.

import std/[algorithm, atomics, cpuinfo, math, os, streams, strformat, strutils, tables, times]
import ../src/[tft_rng, tft_types, tft_judge, tft_ternary, tft_combat, tft_policy, tft_engine]

type
  SplitRng = object
    estado: uint64

proc proximo(r: var SplitRng): uint64 =
  r.estado = r.estado + 0x9e3779b97f4a7c15'u64
  var z = r.estado
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc uniforme(r: var SplitRng): float64 =
  (r.proximo() shr 11).float64 / (1'u64 shl 53).float64

proc embaralhar[T](r: var SplitRng, s: var seq[T]) =
  for i in countdown(s.len - 1, 1):
    let j = int(r.uniforme() * (i + 1).float64)
    swap(s[i], s[j])

type
  RealBoard = object
    placement: int
    nivel: int
    baseline: float64
    board: Board

  RealLobby = array[8, RealBoard]

proc loadTestLobbies(cachePath: string, maxLobbies: int): seq[RealLobby] =
  var fs = newFileStream(cachePath, fmRead)
  if fs == nil:
    quit("Erro ao abrir cache: " & cachePath)
  defer: fs.close()

  var magic = newString(8)
  if fs.readData(addr magic[0], 8) != 8 or magic != "TFTCS1\0\0":
    quit("Cache invalido: " & cachePath)

  var unitMap = initTable[string, int]()
  for u in 0..<NumUnits:
    unitMap[UnitCatalog[u].characterId] = u
  var itemMap = initTable[string, int]()
  for it in 0..<NumItems:
    itemMap[ItemCatalog[it]] = it

  let nFeat = fs.readInt32().int
  let nMatch = fs.readInt32().int
  discard fs.readInt32() # puladas

  var featKind = newSeq[uint8](nFeat) # 0=other, 1=unit, 2=item
  var featObj = newSeq[int](nFeat)
  var featStar = newSeq[int](nFeat)
  var isSet19Feat = newSeq[bool](nFeat)
  var isUnitFeat = newSeq[bool](nFeat)

  for i in 0..<nFeat:
    let sl = fs.readInt32().int
    var s = newString(sl)
    if sl > 0: discard fs.readData(addr s[0], sl)
    if s.startsWith("U:"):
      isUnitFeat[i] = true
      isSet19Feat[i] = s.startsWith("U:DA_") and ("19" in s)
      let parts = s.split(':')
      if parts.len >= 3:
        let cid = parts[1..^2].join(":")
        if unitMap.hasKey(cid):
          featKind[i] = 1'u8
          featObj[i] = unitMap[cid]
          featStar[i] = clamp(parseInt(parts[^1]), 1, 3)
    else:
      isSet19Feat[i] = true
      if s.startsWith("I:"):
        let iname = s[2..^1]
        if itemMap.hasKey(iname):
          featKind[i] = 2'u8
          featObj[i] = itemMap[iname]

  # Primeira passagem: coleta apenas offsets / validade? Mais simples e rapido:
  # guarda lobbies validos ate construir split igual ao treino.
  # Para manter RAM baixa, armazena apenas indices em memoria dos validos.
  var keptCount = 0
  var validLobbies = newSeqOfCap[RealLobby](220_000)

  for mi in 0..<nMatch:
    let ml = fs.readInt32().int
    if ml > 0:
      var mid = newString(ml)
      discard fs.readData(addr mid[0], ml)
    var lob: RealLobby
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
      var units: seq[UnitInstance] = @[]
      var items: seq[int] = @[]
      for k in 0..<fl:
        let fi = idx32[k].int
        if isUnitFeat[fi] and not isSet19Feat[fi]:
          validSet = false
        case featKind[fi]
        of 1'u8:
          units.add UnitInstance(unitId: featObj[fi], star: featStar[fi], components: [-1, -1, -1], compCount: 0)
        of 2'u8:
          let cnt = clamp(int(round(val[k])), 0, 18)
          for _ in 0..<cnt:
            items.add(featObj[fi])
        else:
          discard
      if validSet and items.len > 0 and units.len > 0:
        # Prioriza equipar itens nas unidades de maior custo/estrela (como no jogo real)
        units.sort(proc(a, b: UnitInstance): int =
          let sa = float64(UnitCatalog[a.unitId].cost) * (if a.star == 1: 1.0 elif a.star == 2: 1.8 else: 3.24)
          let sb = float64(UnitCatalog[b.unitId].cost) * (if b.star == 1: 1.0 elif b.star == 2: 1.8 else: 3.24)
          cmp(sb, sa)
        )
        # Primeiro itens completos, depois componentes
        items.sort(proc(a, b: int): int = cmp(b, a))
        var ui = 0
        for itId in items:
          var placed = false
          for _ in 0..<units.len:
            let pos = ui mod units.len
            if units[pos].compCount < MaxItemsPerUnit:
              units[pos].components[units[pos].compCount] = itId
              inc units[pos].compCount
              inc ui
              placed = true
              break
            inc ui
          if not placed: break
      lob[bi] = RealBoard(
        placement: pl,
        nivel: nv,
        baseline: se.float64 + 0.5 * ti.float64 + nv.float64,
        board: Board(units: units, level: nv)
      )
    if validSet:
      validLobbies.add(lob)
      inc keptCount

  let nKept = validLobbies.len
  var order = newSeq[int](nKept)
  for i in 0..<nKept: order[i] = i
  var rngSplit = SplitRng(estado: 42)
  rngSplit.embaralhar(order)
  let nTeste = max(1, nKept div 5)
  let takeN = min(maxLobbies, nTeste)
  result = newSeq[RealLobby](takeN)
  for k in 0..<takeN:
    result[k] = validLobbies[order[k]]
  echo &"Cache lido: {nKept} lobbies Set 19 | split teste={nTeste} | avaliados={takeN}"

# --- Arena paralela ---
proc forcaHibrida2048(board: Board): float64 {.nimcall.} =
  if board.level < 7: forcaRegraFixa(board)
  else: forcaTernariaSlot0(board)

proc forcaHibrida512(board: Board): float64 {.nimcall.} =
  if board.level < 7: forcaRegraFixa(board)
  else: forcaTernariaSlot1(board)

type
  ArenaArgs = object
    seed: uint64
    matchCount: int
    nextIdx: ptr Atomic[int]
    judgesBase: array[NumPlayers, JudgeFn]
    policiesBase: array[NumPlayers, PolicyParams]
    kindsBase: array[NumPlayers, int]
    sumPlace: ptr array[4, Atomic[int]]
    top4Cnt: ptr array[4, Atomic[int]]
    top1Cnt: ptr array[4, Atomic[int]]
    gamesCnt: ptr array[4, Atomic[int]]
    uniqueOk: ptr Atomic[int]

proc arenaWorker(args: ArenaArgs) {.thread.} =
  while true:
    let mIdx = args.nextIdx[].fetchAdd(1)
    if mIdx >= args.matchCount:
      break
    # Rotaciona assentos a cada partida para eliminar qualquer vies de indice
    var judges: array[NumPlayers, JudgeFn]
    var policies: array[NumPlayers, PolicyParams]
    var kinds: array[NumPlayers, int]
    let rot = mIdx mod NumPlayers
    for i in 0..<NumPlayers:
      let src = (i + rot) mod NumPlayers
      judges[i] = args.judgesBase[src]
      policies[i] = args.policiesBase[src]
      kinds[i] = args.kindsBase[src]

    var res: MatchResult
    {.gcsafe.}:
      res = simulateArenaMatch(args.seed, mIdx + 1, judges, policies, cmMechanical)
    var seen: array[1..NumPlayers, bool]
    var ok = true
    for i in 0..<NumPlayers:
      let pl = res.players[i].placement
      if pl < 1 or pl > NumPlayers or seen[pl]:
        ok = false
      else:
        seen[pl] = true
      let k = kinds[i]
      discard args.sumPlace[][k].fetchAdd(pl)
      discard args.gamesCnt[][k].fetchAdd(1)
      if pl <= 4: discard args.top4Cnt[][k].fetchAdd(1)
      if pl == 1: discard args.top1Cnt[][k].fetchAdd(1)
    if ok:
      discard args.uniqueOk[].fetchAdd(1)

proc runArena(title: string,
              matchCount: int,
              seed: uint64,
              judgesBase: array[NumPlayers, JudgeFn],
              policiesBase: array[NumPlayers, PolicyParams],
              labels: array[4, string]) =
  echo ""
  echo &"=== {title} ==="
  let nThreads = max(1, min(countProcessors(), 12))
  var nextIdx: Atomic[int]
  nextIdx.store(0)
  var sumPlace: array[4, Atomic[int]]
  var top4Cnt: array[4, Atomic[int]]
  var top1Cnt: array[4, Atomic[int]]
  var gamesCnt: array[4, Atomic[int]]
  var uniqueOk: Atomic[int]
  uniqueOk.store(0)
  for k in 0..3:
    sumPlace[k].store(0)
    top4Cnt[k].store(0)
    top1Cnt[k].store(0)
    gamesCnt[k].store(0)

  let t0 = epochTime()
  var threads = newSeq[Thread[ArenaArgs]](nThreads)
  let args = ArenaArgs(
    seed: seed,
    matchCount: matchCount,
    nextIdx: addr nextIdx,
    judgesBase: judgesBase,
    policiesBase: policiesBase,
    kindsBase: [0, 0, 1, 1, 2, 2, 3, 3],
    sumPlace: addr sumPlace,
    top4Cnt: addr top4Cnt,
    top1Cnt: addr top1Cnt,
    gamesCnt: addr gamesCnt,
    uniqueOk: addr uniqueOk
  )
  for ti in 0..<nThreads:
    createThread(threads[ti], arenaWorker, args)
  joinThreads(threads)
  let dt = epochTime() - t0

  echo &"Partidas: {matchCount} | colocacoes unicas 1..8: {uniqueOk.load()}/{matchCount} | threads={nThreads} | tempo={dt:.2f}s ({matchCount.float64 * 60.0 / max(0.001, dt):.0f} partidas/min)"
  echo "Agente                    | Jogos | Coloc. Media | Top 4 % | Top 1 %"
  echo "--------------------------+-------+--------------+---------+--------"
  for k in 0..3:
    let g = gamesCnt[k].load()
    let avgP = sumPlace[k].load().float64 / max(1, g).float64
    let t4 = 100.0 * top4Cnt[k].load().float64 / max(1, g).float64
    let t1 = 100.0 * top1Cnt[k].load().float64 / max(1, g).float64
    echo &"{labels[k]:<25} | {g:>5} | {avgP:>12.3f} | {t4:>6.1f}% | {t1:>5.1f}%"

proc loadAllModels() =
  ativarEnsembleSlot(0, @[
    "trabalho/pesos_234k_patch/pesos_ternario_2048_s1.bin",
    "trabalho/pesos_234k_patch/pesos_ternario_2048_s2.bin",
    "trabalho/pesos_234k_patch/pesos_ternario_2048_s3.bin",
    "trabalho/pesos_234k_patch/pesos_ternario_2048_s4.bin"
  ])
  ativarEnsembleSlot(1, @[
    "trabalho/pesos_234k_patch/pesos_ternario_512_s1.bin",
    "trabalho/pesos_234k_patch/pesos_ternario_512_s2.bin",
    "trabalho/pesos_234k_patch/pesos_ternario_512_s3.bin",
    "trabalho/pesos_234k_patch/pesos_ternario_512_s4.bin"
  ])
  ativarEnsembleSlot(2, @["pesos/pesos_ternario_512.bin"])

proc main() =
  var diagMode = false
  for i in 1..paramCount():
    if paramStr(i) == "--diag":
      diagMode = true

  let cachePath = "trabalho/dataset_234k.bin"
  loadAllModels()

  if diagMode:
    echo "=== EXP 1: Check de Reconstrucao (Board real, 1.000 lobbies / 28.000 pares) ==="
    let testLobbies = loadTestLobbies(cachePath, 1000)
    var ok2048, ok2048Same, ok512, ok512Same, okFixa, okFixaSame, okMech, okMechSame = 0
    var totalPairs, totalSame = 0
    var rngEval = initRng(20270102'u64)

    for li in 0..<testLobbies.len:
      let lob = testLobbies[li]
      var s2048, s512, sFixa: array[8, float64]
      for bi in 0..7:
        s2048[bi] = forcaTernariaSlot0(lob[bi].board)
        s512[bi] = forcaTernariaSlot1(lob[bi].board)
        sFixa[bi] = forcaRegraFixa(lob[bi].board)
      for a in 0..6:
        for b in (a + 1)..7:
          if lob[a].placement == lob[b].placement: continue
          let realAWon = lob[a].placement < lob[b].placement
          let c2048 = (s2048[a] > s2048[b]) == realAWon
          let c512 = (s512[a] > s512[b]) == realAWon
          let cFixa = (sFixa[a] > sFixa[b]) == realAWon
          let cMech = resolveMechanicalCombat(lob[a].board, lob[b].board, rngEval).aWon == realAWon
          inc totalPairs
          if c2048: inc ok2048
          if c512: inc ok512
          if cFixa: inc okFixa
          if cMech: inc okMech
          if lob[a].nivel == lob[b].nivel:
            inc totalSame
            if c2048: inc ok2048Same
            if c512: inc ok512Same
            if cFixa: inc okFixaSame
            if cMech: inc okMechSame

    echo &"Pares: {totalPairs} | mesmo nivel: {totalSame}"
    echo &"  Ensemble 4x2048 (Board): geral {100.0 * ok2048.float64 / totalPairs.float64:.2f}% | mesmo nivel {100.0 * ok2048Same.float64 / totalSame.float64:.2f}%"
    echo &"  Ensemble 4x512  (Board): geral {100.0 * ok512.float64 / totalPairs.float64:.2f}% | mesmo nivel {100.0 * ok512Same.float64 / totalSame.float64:.2f}%"
    echo &"  Regra Fixa      (Board): geral {100.0 * okFixa.float64 / totalPairs.float64:.2f}% | mesmo nivel {100.0 * okFixaSame.float64 / totalSame.float64:.2f}%"
    echo &"  Combate Mecanico       : geral {100.0 * okMech.float64 / totalPairs.float64:.2f}% | mesmo nivel {100.0 * okMechSame.float64 / totalSame.float64:.2f}%"

    # Exp 2: Isolar deployBestBoard (wJudgeDelta = 0.0 para todos)
    var pZero: array[NumPlayers, PolicyParams]
    var pol0 = defaultPolicy()
    pol0.wJudgeDelta = 0.0
    for i in 0..<NumPlayers: pZero[i] = pol0
    let jRaw: array[NumPlayers, JudgeFn] = [
      forcaTernariaSlot0, forcaTernariaSlot0,
      forcaTernariaSlot1, forcaTernariaSlot1,
      forcaTernariaSlot2, forcaTernariaSlot2,
      forcaRegraFixa, forcaRegraFixa
    ]
    let lblRaw: array[4, string] = ["Ensemble 4x2048 (P:*)", "Ensemble 4x512  (P:*)", "Single 512      (P:*)", "Regra Fixa"]
    runArena("EXP 2: Isolar deployBestBoard (wJudgeDelta=0.0, 400 partidas)", 400, 20270102'u64, jRaw, pZero, lblRaw)

    # Exp 3a: Hibrido (level < 7 -> Regra Fixa, level >= 7 -> Neural) com wJudgeDelta = 0.0
    let jHib: array[NumPlayers, JudgeFn] = [
      forcaHibrida2048, forcaHibrida2048,
      forcaHibrida512, forcaHibrida512,
      forcaTernariaSlot0, forcaTernariaSlot0,
      forcaRegraFixa, forcaRegraFixa
    ]
    let lblHib: array[4, string] = ["Hibrido lv>=7 4x2048", "Hibrido lv>=7 4x512", "Puro 4x2048 (P:*)", "Regra Fixa"]
    runArena("EXP 3A: Hibrido lv>=7 (wJudgeDelta=0.0, 400 partidas)", 400, 20270102'u64, jHib, pZero, lblHib)

    # Exp 3b: Hibrido lv>=7 com wJudgeDelta calibrado (Regra Fixa=0.3, Neural=15.0)
    var pCal: array[NumPlayers, PolicyParams]
    var polNeural = defaultPolicy(); polNeural.wJudgeDelta = 15.0
    var polFixa = defaultPolicy(); polFixa.wJudgeDelta = 0.3
    for i in 0..5: pCal[i] = polNeural
    pCal[6] = polFixa
    pCal[7] = polFixa
    runArena("EXP 3B: Escala calibrada (Neural=15.0 vs Fixa=0.3, 400 partidas)", 400, 20270102'u64, jHib, pCal, lblHib)
    return

  echo "=== CHECK A: Fidelidade do Motor Mecanico em Partidas Reais ==="
  let tA0 = epochTime()
  let testLobbies = loadTestLobbies(cachePath, 1000)

  var okMech, okMechSameLv, okBase, okBaseSameLv = 0
  var totalPairs, totalSameLv = 0
  var sumDur = 0.0
  var rngEval = initRng(20270102'u64)

  for li in 0..<testLobbies.len:
    let lob = testLobbies[li]
    for a in 0..6:
      for b in (a + 1)..7:
        if lob[a].placement == lob[b].placement: continue
        let realAWon = lob[a].placement < lob[b].placement
        let cr = resolveMechanicalCombat(lob[a].board, lob[b].board, rngEval)
        let mechCorrect = cr.aWon == realAWon
        let baseCorrect = (lob[a].baseline > lob[b].baseline) == realAWon
        inc totalPairs
        sumDur += cr.durationSec.float64
        if mechCorrect: inc okMech
        if baseCorrect: inc okBase
        if lob[a].nivel == lob[b].nivel:
          inc totalSameLv
          if mechCorrect: inc okMechSameLv
          if baseCorrect: inc okBaseSameLv

  let dtA = epochTime() - tA0
  let mechPct = 100.0 * okMech.float64 / max(1, totalPairs).float64
  let mechSamePct = 100.0 * okMechSameLv.float64 / max(1, totalSameLv).float64
  let basePct = 100.0 * okBase.float64 / max(1, totalPairs).float64
  let baseSamePct = 100.0 * okBaseSameLv.float64 / max(1, totalSameLv).float64
  echo &"Tempo Check A: {dtA:.2f}s | pares={totalPairs} | mesmo nivel={totalSameLv} | duracao media luta={sumDur / max(1, totalPairs).float64:.1f}s"
  echo &"  Baseline simples: geral {basePct:.2f}% | mesmo nivel {baseSamePct:.2f}%"
  echo &"  Combate mecanico: geral {mechPct:.2f}% | mesmo nivel {mechSamePct:.2f}%"

  var basePol = defaultPolicy()
  basePol.wJudgeDelta = 3.0
  var policies: array[NumPlayers, PolicyParams]
  for i in 0..<NumPlayers: policies[i] = basePol
  let jBase: array[NumPlayers, JudgeFn] = [
    forcaTernariaSlot0, forcaTernariaSlot0,
    forcaTernariaSlot1, forcaTernariaSlot1,
    forcaTernariaSlot2, forcaTernariaSlot2,
    forcaRegraFixa, forcaRegraFixa
  ]
  let lblBase: array[4, string] = ["Ensemble 4x2048 (P:*)", "Ensemble 4x512  (P:*)", "Single 512      (P:*)", "Regra Fixa"]
  runArena("CHECK B: Arena Nao-Circular (400 partidas, cmMechanical)", 400, 20270102'u64, jBase, policies, lblBase)

when isMainModule:
  main()
