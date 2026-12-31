## Armazenamento nativo de partidas TFT em container binario mbvm-db (.mbvm8k2).
## Modela cada partida como no "match" ligado via CSR a 8 nos "board" (RelComposition).

import std/strutils
import mbvm/[csr, mbvm8k2]
import tft_types

proc salvarPartidasMbvm*(caminho: string, partidas: openArray[MatchResult]) =
  let totalNodes = partidas.len * (1 + NumPlayers)
  var symbols = newSeqOfCap[SymbolEntry](totalNodes)
  var adj = newSeq[seq[GraphEdge]](totalNodes)

  for res in partidas:
    let matchNodeId = int32(symbols.len)
    symbols.add(SymbolEntry(
      id: matchNodeId,
      name: res.matchId,
      pkg: "tft",
      kind: "match",
      signature: "seed=" & $res.seed & ";rounds=" & $res.rounds & ";len=" & formatFloat(res.gameLength, ffDecimal, 1),
      fields: @[]
    ))

    for i in 0..<NumPlayers:
      let p = res.players[i]
      let boardNodeId = int32(symbols.len)
      var fields = newSeqOfCap[string](p.units.len + p.traits.len + 8)
      for u in p.units:
        let cid = UnitCatalog[u.unitId].characterId
        fields.add("U:" & cid & ":" & $u.star)
        for k in 0..<u.compCount:
          fields.add("I:" & ComponentCatalog[u.components[k]])
      for t in p.traits:
        if t.tierCurrent > 0:
          fields.add("T:" & t.name & ":" & $t.tierCurrent)

      symbols.add(SymbolEntry(
        id: boardNodeId,
        name: res.matchId & ":p" & $p.id,
        pkg: "tft",
        kind: "board",
        signature: "pl=" & $p.placement &
                   ";lv=" & $p.level &
                   ";gold=" & $p.goldLeft &
                   ";round=" & $p.lastRound &
                   ";power=" & formatFloat(p.finalPower, ffDecimal, 3),
        fields: fields
      ))
      adj[matchNodeId.int].add(GraphEdge(target: boardNodeId, rel: RelComposition))

  let graph = initCSRGraph(totalNodes, adj)
  saveMbvm8k2(caminho, symbols, graph)

proc carregarResumoMbvm*(caminho: string): tuple[matches, boards, edges: int] =
  let (symbols, graph) = loadMbvm8k2(caminho)
  for sym in symbols:
    if sym.kind == "match":
      inc result.matches
    elif sym.kind == "board":
      inc result.boards
  result.edges = graph.edgeCount
