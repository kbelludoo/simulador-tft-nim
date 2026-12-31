## CLI do simulador offline de TFT em Nim puro (Fase 3 da IA ternaria).

import std/[parseopt, strutils, monotimes, times, os]
import src/[tft_types, tft_judge, tft_engine, tft_export]

proc placementsValid(res: MatchResult): bool =
  var seen: array[1..NumPlayers, bool]
  for i in 0..<NumPlayers:
    let pl = res.players[i].placement
    if pl < 1 or pl > NumPlayers or seen[pl]:
      return false
    seen[pl] = true
  true

proc printUsage() =
  echo "Uso: simulador_tft [--partidas:N] [--semente:S] [--saida:DIR] [--detalhes]"

proc main() =
  var numPartidas = 1
  var semente: uint64 = 42'u64
  var saidaDir = ""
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
      of "saida", "o":
        saidaDir = p.val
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

  if numPartidas <= 0:
    stderr.writeLine "Erro: --partidas deve ser >= 1."
    quit(2)

  if saidaDir.len > 0:
    createDir(saidaDir)

  let t0 = getMonoTime()
  var validas = 0
  var totalRodadas = 0
  var maxJsonBytes = 0

  for idx in 1..numPartidas:
    let res = simulateMatch(semente, idx, forcaRegraFixa)
    if placementsValid(res):
      inc validas
    totalRodadas += res.rounds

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

  echo "Partidas simuladas: ", numPartidas
  echo "Colocacoes unicas 1..8: ", validas, "/", numPartidas
  echo "Media de rodadas: ", formatFloat(totalRodadas.float64 / numPartidas.float64, ffDecimal, 2)
  echo "Tempo total (ms): ", elapsedMs
  echo "Velocidade (partidas/min): ", formatFloat(partidasPorMin, ffDecimal, 0)
  if saidaDir.len > 0:
    echo "Maior arquivo JSON (bytes): ", maxJsonBytes

  if validas != numPartidas:
    stderr.writeLine "FALHA: nem todas as partidas tiveram colocacoes unicas 1..8."
    quit(1)

main()
