## CLI do simulador offline de TFT em Nim puro (Fase 3 da IA ternaria).

import std/[parseopt, strutils, monotimes, times, os, cpuinfo]
import src/[tft_types, tft_judge, tft_ternary, tft_engine, tft_export, tft_mbvm_store]

type
  WorkerArg = object
    startIdx: int
    endIdx: int
    semente: uint64
    judge: JudgeFn
    validas: ptr int
    rodadas: ptr int
    batchPtr: ptr UncheckedArray[MatchResult]
    saveBatch: bool

proc placementsValid(res: MatchResult): bool =
  var seen: array[1..NumPlayers, bool]
  for i in 0..<NumPlayers:
    let pl = res.players[i].placement
    if pl < 1 or pl > NumPlayers or seen[pl]:
      return false
    seen[pl] = true
  true

proc workerProc(arg: WorkerArg) {.thread.} =
  {.gcsafe.}:
    var localValid = 0
    var localRounds = 0
    for idx in arg.startIdx..arg.endIdx:
      let res = simulateMatch(arg.semente, idx, arg.judge)
      if placementsValid(res):
        inc localValid
      localRounds += res.rounds
      if arg.saveBatch:
        arg.batchPtr[idx - 1] = res
    arg.validas[] = localValid
    arg.rodadas[] = localRounds

proc printUsage() =
  echo "Uso: simulador_tft [--partidas:N] [--semente:S] [--threads:N] [--saida:DIR] [--mbvm:ARQ.mbvm8k2] [--pesos:ARQ] [--bench-julgadora:N] [--detalhes]"

proc makeSampleBoard(): Board =
  result.level = 8
  result.units = @[
    UnitInstance(unitId: 0,  star: 2, components: [0, 1, 2], compCount: 3),
    UnitInstance(unitId: 5,  star: 2, components: [3, 4, -1], compCount: 2),
    UnitInstance(unitId: 14, star: 2, components: [5, -1, -1], compCount: 1),
    UnitInstance(unitId: 27, star: 2, components: [-1, -1, -1], compCount: 0),
    UnitInstance(unitId: 39, star: 2, components: [6, 7, -1], compCount: 2),
    UnitInstance(unitId: 40, star: 1, components: [-1, -1, -1], compCount: 0),
    UnitInstance(unitId: 51, star: 1, components: [0, -1, -1], compCount: 1),
    UnitInstance(unitId: 52, star: 1, components: [-1, -1, -1], compCount: 0)
  ]

proc main() =
  var numPartidas = 1
  var semente: uint64 = 42'u64
  var numThreads = 1
  var saidaDir = ""
  var mbvmPath = ""
  var pesosPath = ""
  var benchN = 0
  var detalhes = false

  var p = initOptParser(commandLineParams())
  while true:
    p.next()
    case p.kind
    of cmdEnd: break
    of cmdLongOption, cmdShortOption:
      case p.key.toLowerAscii()
      of "partidas", "n":
        numPartidas = parseInt(p.val)
      of "semente", "s":
        semente = parseBiggestUInt(p.val)
      of "threads", "t":
        let rawT = parseInt(p.val)
        numThreads = if rawT <= 0: max(1, countProcessors()) else: rawT
      of "saida", "o":
        saidaDir = p.val
      of "mbvm", "m":
        mbvmPath = p.val
      of "pesos", "p":
        pesosPath = p.val
      of "bench-julgadora", "b":
        benchN = parseInt(p.val)
      of "detalhes", "d":
        detalhes = true
      of "help", "h":
        printUsage()
        quit(0)
      else:
        stderr.writeLine "Opcao desconhecida: " & p.key
        printUsage()
        quit(2)
    of cmdArgument:
      stderr.writeLine "Argumento inesperado: " & p.key
      quit(2)

  var judge: JudgeFn = forcaRegraFixa
  var judgeName = "regra-fixa"
  if pesosPath.len > 0:
    if ',' in pesosPath:
      var paths: seq[string] = @[]
      for part in pesosPath.split(','):
        let trimmed = part.strip()
        if trimmed.len > 0: paths.add(trimmed)
      ativarEnsembleTernario(paths)
      judge = forcaTernariaEnsemble
      judgeName = "ensemble-" & $paths.len & "x(" & $gTernaryModel.entrada & "x" & $gTernaryModel.oculto & ")"
    else:
      ativarJulgadoraTernaria(pesosPath)
      judge = forcaTernaria
      judgeName = "ternaria(" & $gTernaryModel.entrada & "x" & $gTernaryModel.oculto & ")"

  if benchN > 0:
    let b = makeSampleBoard()
    # Warm-up
    var sink = 0.0
    for _ in 0..<100:
      sink += judge(b)
    let t0 = getMonoTime()
    for _ in 0..<benchN:
      sink += judge(b)
    let elapsedUs = inMicroseconds(getMonoTime() - t0)
    let elapsedMs = elapsedUs.float64 / 1000.0
    let msPerEval = elapsedMs / benchN.float64
    let evalsPerSec = (benchN.float64 / max(elapsedUs.float64, 1.0)) * 1_000_000.0
    echo "Julgadora: ", judgeName
    echo "Avaliacoes: ", benchN
    echo "Tempo total (ms): ", formatFloat(elapsedMs, ffDecimal, 3)
    echo "Tempo por avaliacao (ms): ", formatFloat(msPerEval, ffDecimal, 5)
    echo "Avaliacoes/segundo: ", formatFloat(evalsPerSec, ffDecimal, 0)
    echo "Checksum (anti-DCE): ", formatFloat(sink, ffDecimal, 4)
    return

  if numPartidas <= 0:
    stderr.writeLine "Erro: --partidas deve ser >= 1."
    quit(2)

  if saidaDir.len > 0:
    createDir(saidaDir)

  let t0 = getMonoTime()
  var validas = 0
  var totalRodadas = 0
  var maxJsonBytes = 0
  var mbvmBatch: seq[MatchResult] = @[]
  if mbvmPath.len > 0:
    mbvmBatch = newSeq[MatchResult](numPartidas)

  let useParallel = numThreads > 1 and numPartidas >= 4 and saidaDir.len == 0 and not detalhes
  let activeThreads = if useParallel: min(numThreads, numPartidas) else: 1

  if useParallel:
    var threads = newSeq[Thread[WorkerArg]](activeThreads)
    var wValid = newSeq[int](activeThreads)
    var wRounds = newSeq[int](activeThreads)
    let baseChunk = numPartidas div activeThreads
    let rem = numPartidas mod activeThreads
    var curStart = 1
    let batchPtr = if mbvmPath.len > 0: cast[ptr UncheckedArray[MatchResult]](addr mbvmBatch[0]) else: nil
    for ti in 0..<activeThreads:
      let chunk = baseChunk + (if ti < rem: 1 else: 0)
      let curEnd = curStart + chunk - 1
      createThread(threads[ti], workerProc, WorkerArg(
        startIdx: curStart,
        endIdx: curEnd,
        semente: semente,
        judge: judge,
        validas: addr wValid[ti],
        rodadas: addr wRounds[ti],
        batchPtr: batchPtr,
        saveBatch: mbvmPath.len > 0
      ))
      curStart = curEnd + 1
    joinThreads(threads)
    for ti in 0..<activeThreads:
      validas += wValid[ti]
      totalRodadas += wRounds[ti]
  else:
    for idx in 1..numPartidas:
      let res = simulateMatch(semente, idx, judge)
      if placementsValid(res):
        inc validas
      totalRodadas += res.rounds

      if mbvmPath.len > 0:
        mbvmBatch[idx - 1] = res

      if saidaDir.len > 0:
        let payload = toDatasetJson(res)
        if payload.len > maxJsonBytes:
          maxJsonBytes = payload.len
        writeFile(saidaDir / (res.matchId & ".json"), payload)

      if detalhes and idx <= 5:
        echo "=== Partida ", res.matchId, " (rodadas=", res.rounds, ") ==="
        for j in 0..<NumPlayers:
          let pl = res.players[j]
          echo "  P", pl.id,
               " | colocacao=", pl.placement,
               " | nivel=", pl.level,
               " | ouro=", pl.goldLeft,
               " | units=", pl.units.len,
               " | traits=", pl.traits.len,
               " | dano=", pl.totalDamageToPlayers,
               " | elims=", pl.playersEliminated,
               " | forca=", formatFloat(pl.finalPower, ffDecimal, 2)

  let elapsedMs = inMilliseconds(getMonoTime() - t0)
  let elapsedSec = max(elapsedMs.float64 / 1000.0, 0.0001)
  let partidasPorMin = (numPartidas.float64 / elapsedSec) * 60.0

  echo "Julgadora: ", judgeName, " | threads=", activeThreads
  echo "Partidas simuladas: ", numPartidas
  echo "Colocacoes unicas 1..8: ", validas, "/", numPartidas
  echo "Media de rodadas: ", formatFloat(totalRodadas.float64 / numPartidas.float64, ffDecimal, 2)
  echo "Tempo total (ms): ", elapsedMs
  echo "Velocidade (partidas/min): ", formatFloat(partidasPorMin, ffDecimal, 0)
  if saidaDir.len > 0:
    echo "Maior arquivo JSON (bytes): ", maxJsonBytes
  if mbvmPath.len > 0:
    let mbvmDir = parentDir(mbvmPath)
    if mbvmDir.len > 0:
      createDir(mbvmDir)
    salvarPartidasMbvm(mbvmPath, mbvmBatch)
    let fSize = getFileSize(mbvmPath)
    let resumo = carregarResumoMbvm(mbvmPath)
    echo "MBVM-DB gravado: ", mbvmPath, " (", fSize, " bytes)"
    echo "MBVM-DB verificado: matches=", resumo.matches, " boards=", resumo.boards, " edges=", resumo.edges

  if validas != numPartidas:
    stderr.writeLine "FALHA: nem todas as partidas tiveram colocacoes unicas 1..8."
    quit(1)

main()
