## Auditoria de fidelidade do simulador contra o dataset real (100% Nim puro).
## Compara distribuicao de nivel, rodadas, ouro, estrelas, itens, traits e top unidades.

import std/[algorithm, json, os, strformat, strutils, tables]
import ../src/[tft_types, tft_ternary, tft_policy, tft_engine]

type Stats = object
  boards: int
  matches: int
  sumRound: float64
  sumLevel: float64
  sumGold: float64
  sumUnits: float64
  sumStar: float64
  sumItems: float64
  sumTraits: float64
  cntUnits: int
  starDist: array[1..3, int]
  lvlDist: array[0..3, int] # <=7, 8, 9, 10
  unitFreq: Table[string, int]

proc initStats(): Stats =
  result.unitFreq = initTable[string, int]()

proc addBoard(s: var Stats, lastRound, level, gold: int,
              units: openArray[tuple[cid: string, star, items: int]],
              activeTraits: int) =
  inc s.boards
  s.sumRound += lastRound.float64
  s.sumLevel += level.float64
  s.sumGold += gold.float64
  s.sumUnits += units.len.float64
  s.sumTraits += activeTraits.float64
  let bucket =
    if level <= 7: 0
    elif level == 8: 1
    elif level == 9: 2
    else: 3
  inc s.lvlDist[bucket]
  for u in units:
    let st = clamp(u.star, 1, 3)
    inc s.cntUnits
    inc s.starDist[st]
    s.sumStar += st.float64
    s.sumItems += u.items.float64
    s.unitFreq[u.cid] = s.unitFreq.getOrDefault(u.cid, 0) + 1

proc topUnits(s: Stats, k = 5): string =
  var arr: seq[tuple[cnt: int, cid: string]] = @[]
  for cid, cnt in s.unitFreq:
    arr.add((cnt, cid))
  arr.sort(proc(a, b: tuple[cnt: int, cid: string]): int = cmp(b.cnt, a.cnt))
  var parts: seq[string] = @[]
  for i in 0..<min(k, arr.len):
    let pct = arr[i].cnt.float64 / max(s.boards, 1).float64 * 100.0
    parts.add(&"{arr[i].cid} ({pct:.1f}%)")
  parts.join(", ")

proc main() =
  let dirReal = if paramCount() >= 1: paramStr(1) else: "trabalho/dataset_vps/partidas"
  let pesosPath = if paramCount() >= 2: paramStr(2) else: "pesos/pesos_ternario_512.bin"
  let polPath = if paramCount() >= 3: paramStr(3) else: "pesos/politica_autojogo.json"
  let nSim = 1000

  var realSt = initStats()
  for fn in walkFiles(dirReal / "*.json"):
    var j: JsonNode
    try:
      j = parseJson(readFile(fn))
    except CatchableError:
      continue
    let info = j.getOrDefault("dados").getOrDefault("info")
    if info.isNil or info.getOrDefault("queue_id").getInt() != 1100:
      continue
    let parts = info.getOrDefault("participants")
    if parts.isNil or parts.kind != JArray or parts.len != 8:
      continue
    inc realSt.matches
    for p in parts:
      var us: seq[tuple[cid: string, star, items: int]] = @[]
      for u in p["units"]:
        let cid = u.getOrDefault("character_id").getStr()
        if cid.len == 0: continue
        let st = u.getOrDefault("tier").getInt(1)
        let it = if u.hasKey("itemNames") and u["itemNames"].kind == JArray: u["itemNames"].len else: 0
        us.add((cid, st, it))
      var actTr = 0
      for tr in p["traits"]:
        if tr.getOrDefault("tier_current").getInt(0) > 0:
          inc actTr
      realSt.addBoard(
        p.getOrDefault("last_round").getInt(0),
        p.getOrDefault("level").getInt(0),
        p.getOrDefault("gold_left").getInt(0),
        us, actTr
      )

  ativarJulgadoraTernaria(pesosPath)
  let pol = loadPolicy(polPath)
  var pols: array[NumPlayers, PolicyParams]
  for i in 0..<NumPlayers: pols[i] = pol

  var simSt = initStats()
  for idx in 1..nSim:
    let res = simulateMatchWithPolicies(123456789'u64, idx, forcaTernaria, pols)
    inc simSt.matches
    for i in 0..<NumPlayers:
      let p = res.players[i]
      var us: seq[tuple[cid: string, star, items: int]] = @[]
      for u in p.units:
        us.add((UnitCatalog[u.unitId].characterId, u.star, u.compCount))
      var actTr = 0
      for tr in p.traits:
        if tr.tierCurrent > 0: inc actTr
      simSt.addBoard(p.lastRound, p.level, p.goldLeft, us, actTr)

  let rb = max(realSt.boards, 1).float64
  let sb = max(simSt.boards, 1).float64
  let ru = max(realSt.cntUnits, 1).float64
  let su = max(simSt.cntUnits, 1).float64

  echo &"=== AUDITORIA DE FIDELIDADE (Real: {realSt.matches} partidas | Simulador v3: {simSt.matches} partidas) ==="
  echo "| Metrica | Real | Simulador v3 | Delta |"
  echo "| --- | ---: | ---: | ---: |"
  proc row(nome: string, rVal, sVal: float64) =
    echo "| ", nome, " | ", formatFloat(rVal, ffDecimal, 2), " | ", formatFloat(sVal, ffDecimal, 2), " | ", formatFloat(sVal - rVal, ffDecimal, 2), " |"

  row("last_round medio", realSt.sumRound / rb, simSt.sumRound / sb)
  row("level medio", realSt.sumLevel / rb, simSt.sumLevel / sb)
  row("gold_left medio", realSt.sumGold / rb, simSt.sumGold / sb)
  row("unidades / board", realSt.sumUnits / rb, simSt.sumUnits / sb)
  row("estrela media", realSt.sumStar / ru, simSt.sumStar / su)
  row("itens / board", realSt.sumItems / rb, simSt.sumItems / sb)
  row("traits ativos / board", realSt.sumTraits / rb, simSt.sumTraits / sb)
  row("% unidades 1*", realSt.starDist[1].float64 / ru * 100.0, simSt.starDist[1].float64 / su * 100.0)
  row("% unidades 2*", realSt.starDist[2].float64 / ru * 100.0, simSt.starDist[2].float64 / su * 100.0)
  row("% unidades 3*", realSt.starDist[3].float64 / ru * 100.0, simSt.starDist[3].float64 / su * 100.0)
  row("% level <= 7", realSt.lvlDist[0].float64 / rb * 100.0, simSt.lvlDist[0].float64 / sb * 100.0)
  row("% level 8", realSt.lvlDist[1].float64 / rb * 100.0, simSt.lvlDist[1].float64 / sb * 100.0)
  row("% level 9", realSt.lvlDist[2].float64 / rb * 100.0, simSt.lvlDist[2].float64 / sb * 100.0)
  row("% level 10", realSt.lvlDist[3].float64 / rb * 100.0, simSt.lvlDist[3].float64 / sb * 100.0)
  echo ""
  echo "Top 5 Real:      ", realSt.topUnits(5)
  echo "Top 5 Simulador: ", simSt.topUnits(5)

main()
