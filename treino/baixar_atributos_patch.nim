## Extrai atributos reais de campeoes do Set 19 do CommunityDragon (100% Nim puro)
## e gera:
##   - dados/atributos_set_real.json (editavel em futuros patches)
##   - src/tft_stats_real.nim (const UnitStatsCatalog alinhado a UnitCatalog)

import std/[json, os, osproc, strformat, strutils, tables]

type
  ChampStats = object
    characterId: string
    cost: int
    hp: float64
    damage: float64
    armor: float64
    magicResist: float64
    attackSpeed: float64
    range: float64
    maxMana: float64
    real: bool

proc normKey(s: string): string =
  s.toLowerAscii().replace("_", "").replace(" ", "")

proc jsonFloat(node: JsonNode, key: string, defaultVal: float64): float64 =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return defaultVal
  let v = node[key]
  case v.kind
  of JFloat: v.getFloat()
  of JInt: v.getInt().float64
  else: defaultVal

proc fallbackStats(cost: int): ChampStats =
  case cost
  of 1: ChampStats(cost: 1, hp: 600.0, damage: 45.0, armor: 30.0, magicResist: 30.0, attackSpeed: 0.70, range: 2.0, maxMana: 70.0, real: false)
  of 2: ChampStats(cost: 2, hp: 700.0, damage: 50.0, armor: 35.0, magicResist: 35.0, attackSpeed: 0.75, range: 2.0, maxMana: 75.0, real: false)
  of 3: ChampStats(cost: 3, hp: 800.0, damage: 55.0, armor: 40.0, magicResist: 40.0, attackSpeed: 0.75, range: 2.0, maxMana: 80.0, real: false)
  of 4: ChampStats(cost: 4, hp: 950.0, damage: 65.0, armor: 45.0, magicResist: 45.0, attackSpeed: 0.80, range: 2.0, maxMana: 85.0, real: false)
  else: ChampStats(cost: 5, hp: 1100.0, damage: 75.0, armor: 50.0, magicResist: 50.0, attackSpeed: 0.85, range: 2.0, maxMana: 90.0, real: false)

proc main() =
  let catPath = "dados/catalogo_set_real.json"
  var cdPath = "trabalho/cdragon_en_us.json"
  if not fileExists(cdPath):
    if fileExists("trabalho/cdragon_tft.json"):
      cdPath = "trabalho/cdragon_tft.json"
    else:
      createDir("trabalho")
      echo "Baixando CommunityDragon en_us.json..."
      let rc = execCmd("curl.exe -sSL -o trabalho/cdragon_en_us.json https://raw.communitydragon.org/latest/cdragon/tft/en_us.json")
      if rc != 0 or not fileExists(cdPath):
        quit("Falha ao baixar CommunityDragon (exit code " & $rc & ").")

  echo &"Lendo catalogo: {catPath}"
  echo &"Lendo CommunityDragon: {cdPath}"
  let cat = parseJson(readFile(catPath))
  let cd = parseJson(readFile(cdPath))

  if not cd.hasKey("sets") or not cd["sets"].hasKey("19") or not cd["sets"]["19"].hasKey("champions"):
    quit("ERRO: CommunityDragon nao possui sets[\"19\"][\"champions\"].")

  let champsNode = cd["sets"]["19"]["champions"]
  var byExact = initTable[string, JsonNode]()
  var byLower = initTable[string, JsonNode]()
  var byNorm = initTable[string, JsonNode]()
  for ch in champsNode:
    if ch.kind != JObject or not ch.hasKey("apiName"):
      continue
    let api = ch["apiName"].getStr()
    if api.len == 0: continue
    byExact[api] = ch
    byLower[api.toLowerAscii()] = ch
    byNorm[normKey(api)] = ch

  var allStats: seq[ChampStats] = @[]
  var realCount = 0
  var fallbackList: seq[string] = @[]

  for u in cat["units"]:
    let cid = u["character_id"].getStr()
    let cost = u["cost"].getInt()
    var ch: JsonNode = nil
    if byExact.hasKey(cid): ch = byExact[cid]
    elif byLower.hasKey(cid.toLowerAscii()): ch = byLower[cid.toLowerAscii()]
    elif byNorm.hasKey(normKey(cid)): ch = byNorm[normKey(cid)]

    if not ch.isNil and ch.hasKey("stats") and ch["stats"].kind == JObject:
      let st = ch["stats"]
      let fb = fallbackStats(cost)
      let hp = jsonFloat(st, "hp", fb.hp)
      let dmg = jsonFloat(st, "damage", fb.damage)
      let armor = jsonFloat(st, "armor", fb.armor)
      let mr = jsonFloat(st, "magicResist", fb.magicResist)
      let aspd = jsonFloat(st, "attackSpeed", fb.attackSpeed)
      let rng = jsonFloat(st, "range", fb.range)
      let mana = jsonFloat(st, "mana", fb.maxMana)
      allStats.add ChampStats(
        characterId: cid,
        cost: cost,
        hp: hp,
        damage: dmg,
        armor: armor,
        magicResist: mr,
        attackSpeed: aspd,
        range: rng,
        maxMana: mana,
        real: true
      )
      inc realCount
    else:
      var fb = fallbackStats(cost)
      fb.characterId = cid
      allStats.add fb
      fallbackList.add(cid)

  let total = allStats.len
  echo &"Cobertura atributos reais Set 19: {realCount}/{total} unidades reais (fallback: {fallbackList.len})"
  if fallbackList.len > 0:
    echo "Fallback: ", fallbackList.join(", ")

  # Mostra amostra das primeiras 3 unidades para conferir schema real
  for i in 0..<min(3, allStats.len):
    let s = allStats[i]
    echo &"  amostra[{i}] {s.characterId}: cost={s.cost} hp={s.hp:.1f} ad={s.damage:.1f} armor={s.armor:.1f} mr={s.magicResist:.1f} as={s.attackSpeed:.3f} rng={s.range:.1f} mana={s.maxMana:.1f} real={s.real}"

  # Grava dados/atributos_set_real.json
  var jRoot = newJObject()
  jRoot["source"] = %cdPath
  jRoot["set"] = %"19"
  jRoot["total_units"] = %total
  jRoot["real_units"] = %realCount
  var jUnits = newJArray()
  for s in allStats:
    var ju = newJObject()
    ju["character_id"] = %s.characterId
    ju["cost"] = %s.cost
    ju["hp"] = %s.hp
    ju["damage"] = %s.damage
    ju["armor"] = %s.armor
    ju["magicResist"] = %s.magicResist
    ju["attackSpeed"] = %s.attackSpeed
    ju["range"] = %s.range
    ju["maxMana"] = %s.maxMana
    ju["real"] = %s.real
    jUnits.add(ju)
  jRoot["units"] = jUnits
  writeFile("dados/atributos_set_real.json", jRoot.pretty(2) & "\n")
  echo "Gravado: dados/atributos_set_real.json"

  # Gera src/tft_stats_real.nim alinhado com UnitCatalog
  var nim = newStringOfCap(16384)
  nim.add("## Atributos reais das unidades do Set 19 (gerado por treino/baixar_atributos_patch.nim).\n")
  nim.add("## NAO edite manualmente; regenere ao atualizar dados/atributos_set_real.json.\n\n")
  nim.add("import tft_types\n\n")
  nim.add("type\n")
  nim.add("  UnitStats* = object\n")
  nim.add("    cost*: int\n")
  nim.add("    hp*: float32\n")
  nim.add("    damage*: float32\n")
  nim.add("    armor*: float32\n")
  nim.add("    magicResist*: float32\n")
  nim.add("    attackSpeed*: float32\n")
  nim.add("    range*: float32\n")
  nim.add("    maxMana*: float32\n\n")
  nim.add("const UnitStatsCatalog*: array[NumUnits, UnitStats] = [\n")
  for i, s in allStats:
    let sep = if i + 1 < allStats.len: "," else: ""
    nim.add(&"  UnitStats(cost: {s.cost}, hp: {s.hp:.1f}'f32, damage: {s.damage:.1f}'f32, armor: {s.armor:.1f}'f32, magicResist: {s.magicResist:.1f}'f32, attackSpeed: {s.attackSpeed:.4f}'f32, range: {s.range:.1f}'f32, maxMana: {s.maxMana:.1f}'f32){sep} # {i}: {s.characterId}\n")
  nim.add("]\n")
  writeFile("src/tft_stats_real.nim", nim)
  echo "Gravado: src/tft_stats_real.nim"

when isMainModule:
  main()
