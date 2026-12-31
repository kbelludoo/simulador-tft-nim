## Motor de auto-jogo (self-play) multi-thread em Nim puro.
## Evolui PolicyParams usando a julgadora ternaria 512 e valida em teste cego
## (4 cadeiras aprendidas vs 4 cadeiras regra fixa inicial).

import std/[algorithm, cpuinfo, monotimes, os, parseopt, strutils, times]
import ../src/[tft_rng, tft_types, tft_ternary, tft_policy, tft_engine]

type
  LobbyTask = object
    seed: uint64
    matchIdx: int
    seatIds: array[NumPlayers, int]
    seatPolicies: array[NumPlayers, PolicyParams]

  WorkerArg = object
    startIdx: int
    endIdx: int
    tasksPtr: ptr UncheckedArray[LobbyTask]
    popSize: int
    judge: JudgeFn
    sumPlacePtr: ptr UncheckedArray[int]
    cntTop4Ptr: ptr UncheckedArray[int]
    cntTop1Ptr: ptr UncheckedArray[int]
    cntGamesPtr: ptr UncheckedArray[int]

proc workerEval(arg: WorkerArg) {.thread.} =
  {.gcsafe.}:
    var lPlace = newSeq[int](arg.popSize)
    var lTop4 = newSeq[int](arg.popSize)
    var lTop1 = newSeq[int](arg.popSize)
    var lGames = newSeq[int](arg.popSize)

    for i in arg.startIdx..arg.endIdx:
      let t = arg.tasksPtr[i]
      let res = simulateMatchWithPolicies(t.seed, t.matchIdx, arg.judge, t.seatPolicies)
      for s in 0..<NumPlayers:
        let cid = t.seatIds[s]
        let pl = res.players[s].placement
        lPlace[cid] += pl
        if pl <= 4: inc lTop4[cid]
        if pl == 1: inc lTop1[cid]
        inc lGames[cid]

    for c in 0..<arg.popSize:
      arg.sumPlacePtr[c] = lPlace[c]
      arg.cntTop4Ptr[c] = lTop4[c]
      arg.cntTop1Ptr[c] = lTop1[c]
      arg.cntGamesPtr[c] = lGames[c]

proc runLobbiesParallel(tasks: seq[LobbyTask], popSize: int, nThreads: int, judge: JudgeFn):
    tuple[sumPlace, cntTop4, cntTop1, cntGames: seq[int]] =
  let active = min(max(1, nThreads), tasks.len)
  var tPlace = newSeq[seq[int]](active)
  var tTop4 = newSeq[seq[int]](active)
  var tTop1 = newSeq[seq[int]](active)
  var tGames = newSeq[seq[int]](active)
  var threads = newSeq[Thread[WorkerArg]](active)

  let baseChunk = tasks.len div active
  let rem = tasks.len mod active
  var curStart = 0
  let tasksPtr = cast[ptr UncheckedArray[LobbyTask]](unsafeAddr tasks[0])

  for ti in 0..<active:
    tPlace[ti] = newSeq[int](popSize)
    tTop4[ti] = newSeq[int](popSize)
    tTop1[ti] = newSeq[int](popSize)
    tGames[ti] = newSeq[int](popSize)
    let chunk = baseChunk + (if ti < rem: 1 else: 0)
    let curEnd = curStart + chunk - 1
    createThread(threads[ti], workerEval, WorkerArg(
      startIdx: curStart,
      endIdx: curEnd,
      tasksPtr: tasksPtr,
      popSize: popSize,
      judge: judge,
      sumPlacePtr: cast[ptr UncheckedArray[int]](addr tPlace[ti][0]),
      cntTop4Ptr: cast[ptr UncheckedArray[int]](addr tTop4[ti][0]),
      cntTop1Ptr: cast[ptr UncheckedArray[int]](addr tTop1[ti][0]),
      cntGamesPtr: cast[ptr UncheckedArray[int]](addr tGames[ti][0])
    ))
    curStart = curEnd + 1
  joinThreads(threads)

  result.sumPlace = newSeq[int](popSize)
  result.cntTop4 = newSeq[int](popSize)
  result.cntTop1 = newSeq[int](popSize)
  result.cntGames = newSeq[int](popSize)
  for ti in 0..<active:
    for c in 0..<popSize:
      result.sumPlace[c] += tPlace[ti][c]
      result.cntTop4[c] += tTop4[ti][c]
      result.cntTop1[c] += tTop1[ti][c]
      result.cntGames[c] += tGames[ti][c]

proc avgPolicy(a, b: PolicyParams, wa: float64): PolicyParams =
  let wb = 1.0 - wa
  PolicyParams(
    wCost: a.wCost * wa + b.wCost * wb,
    wPair: a.wPair * wa + b.wPair * wb,
    wStar2: a.wStar2 * wa + b.wStar2 * wb,
    wStar3: a.wStar3 * wa + b.wStar3 * wb,
    wJudgeDelta: a.wJudgeDelta * wa + b.wJudgeDelta * wb,
    wFillBoard: a.wFillBoard * wa + b.wFillBoard * wb,
    reserveGold: a.reserveGold * wa + b.reserveGold * wb,
    panicHp: a.panicHp * wa + b.panicHp * wb,
    levelShift: a.levelShift * wa + b.levelShift * wb,
    lateLevelGold: a.lateLevelGold * wa + b.lateLevelGold * wb,
    rerollGold: a.rerollGold * wa + b.rerollGold * wb,
    rerollPanicHp: a.rerollPanicHp * wa + b.rerollPanicHp * wb,
    maxRerolls: a.maxRerolls * wa + b.maxRerolls * wb,
    minBuyGold: a.minBuyGold * wa + b.minBuyGold * wb
  )

proc main() =
  var geracoes = 15
  var populacao = 16
  var lobbiesPorGer = 160
  var pesosPath = "pesos/pesos_ternario_512.bin"
  var inicialPath = ""
  var modoLiga = false
  var saidaPath = "pesos/politica_autojogo.json"
  var nThreads = 0

  var p = initOptParser(commandLineParams())
  while true:
    p.next()
    case p.kind
    of cmdEnd: break
    of cmdLongOption, cmdShortOption:
      case p.key.toLowerAscii()
      of "geracoes", "g": geracoes = parseInt(p.val)
      of "populacao", "p": populacao = parseInt(p.val)
      of "lobbies", "l": lobbiesPorGer = parseInt(p.val)
      of "pesos": pesosPath = p.val
      of "inicial", "i": inicialPath = p.val
      of "liga": modoLiga = true
      of "saida", "o": saidaPath = p.val
      of "threads", "t": nThreads = parseInt(p.val)
      else: quit("Opcao desconhecida: " & p.key)
    of cmdArgument: discard

  if nThreads <= 0: nThreads = max(1, countProcessors())
  ativarJulgadoraTernaria(pesosPath)
  echo "Julgadora: ", pesosPath, " (", gTernaryModel.entrada, "x", gTernaryModel.oculto, ") | threads=", nThreads
  echo "Auto-jogo: geracoes=", geracoes, " populacao=", populacao, " lobbies/ger=", lobbiesPorGer, " liga=", modoLiga

  let basePol = defaultPolicy()
  let initPol = if inicialPath.len > 0: loadPolicy(inicialPath) else: basePol
  if inicialPath.len > 0:
    echo "Politica inicial (v1): ", inicialPath
  var champion = initPol
  var rng = initRng(20261231'u64)
  let tStart = getMonoTime()

  for gen in 1..geracoes:
    let sigma = 1.0 - 0.72 * (float64(gen - 1) / float64(max(geracoes - 1, 1)))
    var pop = newSeq[PolicyParams](populacao)
    pop[0] = champion
    pop[1] = basePol
    for c in 2..<populacao:
      pop[c] = mutatePolicy(champion, sigma, rng)

    var tasks = newSeq[LobbyTask](lobbiesPorGer)
    var popSizeEval = populacao
    if modoLiga:
      # Hall da Fama: seatId 0..populacao-1 = candidatas; populacao = oponentes (nao ranqueados)
      popSizeEval = populacao + 1
      for li in 0..<lobbiesPorGer:
        let cid = li mod populacao
        let candSeat = li mod NumPlayers
        var task = LobbyTask(seed: uint64(200000 + gen * 1000 + li), matchIdx: li + 1)
        var oppIdx = 0
        for s in 0..<NumPlayers:
          if s == candSeat:
            task.seatIds[s] = cid
            task.seatPolicies[s] = pop[cid]
          else:
            task.seatIds[s] = populacao
            if oppIdx < 5:
              task.seatPolicies[s] = champion
            elif oppIdx == 5:
              task.seatPolicies[s] = initPol
            else:
              task.seatPolicies[s] = basePol
            inc oppIdx
        tasks[li] = task
    else:
      for li in 0..<lobbiesPorGer:
        var order = newSeq[int](populacao)
        for k in 0..<populacao: order[k] = k
        for k in countdown(populacao - 1, 1):
          let j = rng.nextInt(k + 1)
          swap(order[k], order[j])
        var task = LobbyTask(seed: uint64(100000 + gen * 1000 + li), matchIdx: li + 1)
        for s in 0..<NumPlayers:
          let cid = order[s mod populacao]
          task.seatIds[s] = cid
          task.seatPolicies[s] = pop[cid]
        tasks[li] = task

    let stats = runLobbiesParallel(tasks, popSizeEval, nThreads, forcaTernaria)
    var ranked = newSeq[tuple[avgPl: float64, top4: float64, cid: int]](populacao)
    for c in 0..<populacao:
      let g = max(stats.cntGames[c], 1).float64
      ranked[c] = (stats.sumPlace[c].float64 / g, stats.cntTop4[c].float64 / g * 100.0, c)
    ranked.sort(proc(a, b: tuple[avgPl: float64, top4: float64, cid: int]): int =
      result = cmp(a.avgPl, b.avgPl)
      if result == 0: result = cmp(b.top4, a.top4)
    )

    let best = ranked[0]
    let e0 = pop[ranked[0].cid]
    let e1 = pop[ranked[1].cid]
    let e2 = pop[ranked[2].cid]
    let e3 = pop[ranked[3].cid]
    var blended = avgPolicy(avgPolicy(e0, e1, 0.6), avgPolicy(e2, e3, 0.55), 0.7)
    clampPolicy(blended)
    champion = blended

    echo "Ger ", gen, "/", geracoes,
         " | sigma=", formatFloat(sigma, ffDecimal, 2),
         " | melhor=", formatFloat(best.avgPl, ffDecimal, 3),
         " (top4 ", formatFloat(best.top4, ffDecimal, 1), "%)",
         " | pop[0]_champ=", formatFloat(stats.sumPlace[0].float64 / max(stats.cntGames[0], 1).float64, ffDecimal, 3),
         " | base=", formatFloat(stats.sumPlace[1].float64 / max(stats.cntGames[1], 1).float64, ffDecimal, 3)

  let trainSec = inMilliseconds(getMonoTime() - tStart).float64 / 1000.0

  # Validacao cega A (se --inicial foi passado): 1 cadeira v2 vs 7 cadeiras v1 (500 lobbies)
  var improved = true
  const valLobbies = 500
  if inicialPath.len > 0:
    var vTasksA = newSeq[LobbyTask](valLobbies)
    for li in 0..<valLobbies:
      var task = LobbyTask(seed: 88888888'u64, matchIdx: li + 1)
      let v2Seat = li mod NumPlayers
      for s in 0..<NumPlayers:
        let isV2 = (s == v2Seat)
        task.seatIds[s] = if isV2: 0 else: 1
        task.seatPolicies[s] = if isV2: champion else: initPol
      vTasksA[li] = task
    let vsA = runLobbiesParallel(vTasksA, 2, nThreads, forcaTernaria)
    let ga0 = max(vsA.cntGames[0], 1).float64
    let ga1 = max(vsA.cntGames[1], 1).float64
    let avgV2 = vsA.sumPlace[0].float64 / ga0
    let avgV1 = vsA.sumPlace[1].float64 / ga1
    echo "=== Validacao Cega A (", valLobbies, " lobbies, 1 v2 vs 7x v1) ==="
    echo "v2        | placement medio=", formatFloat(avgV2, ffDecimal, 3),
         " | top4=", formatFloat(vsA.cntTop4[0].float64 / ga0 * 100.0, ffDecimal, 1), "%",
         " | top1=", formatFloat(vsA.cntTop1[0].float64 / ga0 * 100.0, ffDecimal, 1), "%"
    echo "7x v1     | placement medio=", formatFloat(avgV1, ffDecimal, 3),
         " | top4=", formatFloat(vsA.cntTop4[1].float64 / ga1 * 100.0, ffDecimal, 1), "%",
         " | top1=", formatFloat(vsA.cntTop1[1].float64 / ga1 * 100.0, ffDecimal, 1), "%"
    improved = avgV2 < 4.5

  # Validacao cega B: 4 cadeiras campea vs 4 cadeiras regra fixa (500 lobbies)
  var vTasks = newSeq[LobbyTask](valLobbies)
  for li in 0..<valLobbies:
    var task = LobbyTask(seed: 99999999'u64, matchIdx: li + 1)
    let flip = li and 1
    for s in 0..<NumPlayers:
      let isLearned = ((s + flip) and 1) == 0
      task.seatIds[s] = if isLearned: 0 else: 1
      task.seatPolicies[s] = if isLearned: champion else: basePol
    vTasks[li] = task

  let vs = runLobbiesParallel(vTasks, 2, nThreads, forcaTernaria)
  let g0 = max(vs.cntGames[0], 1).float64
  let g1 = max(vs.cntGames[1], 1).float64

  echo "=== Validacao Cega B (", valLobbies, " lobbies, 4 aprendidas vs 4 fixas) ==="
  echo "Aprendida | placement medio=", formatFloat(vs.sumPlace[0].float64 / g0, ffDecimal, 3),
       " | top4=", formatFloat(vs.cntTop4[0].float64 / g0 * 100.0, ffDecimal, 1), "%",
       " | top1=", formatFloat(vs.cntTop1[0].float64 / g0 * 100.0, ffDecimal, 1), "%"
  echo "Fixa      | placement medio=", formatFloat(vs.sumPlace[1].float64 / g1, ffDecimal, 3),
       " | top4=", formatFloat(vs.cntTop4[1].float64 / g1 * 100.0, ffDecimal, 1), "%",
       " | top1=", formatFloat(vs.cntTop1[1].float64 / g1 * 100.0, ffDecimal, 1), "%"
  echo "Tempo total treino: ", formatFloat(trainSec, ffDecimal, 1), "s"

  createDir(parentDir(saidaPath))
  if improved:
    savePolicy(champion, saidaPath)
    echo "Politica SUPEROU v1 (avg < 4.5). Salva em: ", saidaPath
  else:
    echo "Politica NAO superou v1 (avg >= 4.5). Mantida politica anterior em: ", saidaPath

main()
