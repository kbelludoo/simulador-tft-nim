## Extrai atributos reais de campeoes do Set 19 do CommunityDragon (entrada local; sem rede)
## e gera:
##   - dados/atributos_set_real.json (editavel em futuros patches)
##   - src/tft_stats_real.nim (const UnitStatsCatalog alinhado a UnitCatalog)
## Uso (novo): baixar_atributos_patch --patch ID --input ARQ.json
## Apenas arquivo local. ID e declaracao do operador, nao prova do patch;
## source_sha1/catalog_sha1 identificam os bytes lidos (nao autenticacao).

import std/[json, math, os, sha1, strformat, strutils, tables]
import ../src/tft_types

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
    fallbackFields: seq[string]

proc normKey(s: string): string =
  s.toLowerAscii().replace("_", "").replace(" ", "")

proc jsonFloat(node: JsonNode, key: string, defaultVal: float64,
               missing: var seq[string]): float64 =
  var valid = false
  if not node.isNil and node.kind == JObject and node.hasKey(key):
    let v = node[key]
    if v.kind in {JFloat, JInt}:
      result = v.getFloat()
      valid = classify(result) notin {fcNan, fcInf, fcNegInf}
      if key in ["hp", "attackSpeed", "range"]: valid = valid and result > 0
      elif key in ["damage", "mana"]: valid = valid and result >= 0
      # A finite float64 can still overflow when converted for inference.
      valid = valid and classify(result.float32) notin {fcNan, fcInf, fcNegInf}
      if key in ["hp", "attackSpeed", "range"]:
        valid = valid and result.float32 > 0
      if valid: return result
  missing.add(key)
  result = defaultVal

proc nimFloat(v: float64): string =
  ## 10 significant digits suffice to roundtrip a float32; no fixed rounding.
  formatFloat(v.float32.float64, ffScientific, 9) & "'f32"

proc fallbackStats(cost: int): ChampStats =
  case cost
  of 1: ChampStats(cost: 1, hp: 600.0, damage: 45.0, armor: 30.0, magicResist: 30.0, attackSpeed: 0.70, range: 2.0, maxMana: 70.0, real: false)
  of 2: ChampStats(cost: 2, hp: 700.0, damage: 50.0, armor: 35.0, magicResist: 35.0, attackSpeed: 0.75, range: 2.0, maxMana: 75.0, real: false)
  of 3: ChampStats(cost: 3, hp: 800.0, damage: 55.0, armor: 40.0, magicResist: 40.0, attackSpeed: 0.75, range: 2.0, maxMana: 80.0, real: false)
  of 4: ChampStats(cost: 4, hp: 950.0, damage: 65.0, armor: 45.0, magicResist: 45.0, attackSpeed: 0.80, range: 2.0, maxMana: 85.0, real: false)
  else: ChampStats(cost: 5, hp: 1100.0, damage: 75.0, armor: 50.0, magicResist: 50.0, attackSpeed: 0.85, range: 2.0, maxMana: 90.0, real: false)

proc main() =
  let catPath = "dados/catalogo_set_real.json"
  var cdPath, patch: string
  var arg = 1
  while arg <= paramCount():
    if arg == paramCount(): quit("Uso: baixar_atributos_patch --patch ID --input ARQ.json")
    case paramStr(arg)
    of "--patch": patch = paramStr(arg + 1)
    of "--input": cdPath = paramStr(arg + 1)
    else: quit("Uso: baixar_atributos_patch --patch ID --input ARQ.json")
    arg += 2
  if patch.len == 0 or "latest" in patch.toLowerAscii() or
      not patch.allCharsInSet({'a'..'z', 'A'..'Z', '0'..'9', '.', '_', '-'}):
    quit("ERRO: informe identidade explicita de patch (nao latest).")
  if cdPath.len == 0 or not fileExists(cdPath):
    quit("ERRO: informe arquivo local --input; nenhum download automatico.")
  echo &"Lendo catalogo: {catPath}"
  echo &"Lendo CommunityDragon: {cdPath}"
  let catRaw = readFile(catPath)
  let cat = parseJson(catRaw)
  let cdRaw = readFile(cdPath)
  let cd = parseJson(cdRaw)
  let sourceSha1 = $secureHash(cdRaw)
  let catalogSha1 = $secureHash(catRaw)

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
    # Duplicate aliases are ambiguous; never substitute the last seen champion.
    template indexUnique(tab: untyped, key: string) =
      if tab.hasKey(key): tab[key] = nil
      else: tab[key] = ch
    indexUnique(byExact, api)
    indexUnique(byLower, api.toLowerAscii())
    indexUnique(byNorm, normKey(api))

  var allStats: seq[ChampStats] = @[]
  var realCount = 0
  var fallbackList: seq[string] = @[]

  # Runtime indexes UnitStatsCatalog with UnitCatalog ids, not input JSON order.
  var catalogCosts = initTable[string, int]()
  for u in cat["units"]:
    let cid = u["character_id"].getStr()
    if catalogCosts.hasKey(cid): quit("ERRO: unidade duplicada no catalogo: " & cid)
    catalogCosts[cid] = u["cost"].getInt()
  if catalogCosts.len != NumUnits: quit("ERRO: tamanho do catalogo nao coincide com UnitCatalog.")
  for i, u in UnitCatalog:
    let cid = u.characterId
    let cost = u.cost
    if u.id != i or catalogCosts.getOrDefault(cid, -1) != cost:
      quit("ERRO: identidade/custo diverge de UnitCatalog: " & cid)
    var ch: JsonNode = nil
    if byExact.hasKey(cid): ch = byExact[cid]
    elif byLower.hasKey(cid.toLowerAscii()): ch = byLower[cid.toLowerAscii()]
    elif byNorm.hasKey(normKey(cid)): ch = byNorm[normKey(cid)]

    if not ch.isNil and ch.hasKey("stats") and ch["stats"].kind == JObject:
      let st = ch["stats"]
      let fb = fallbackStats(cost)
      var missing: seq[string]
      let hp = jsonFloat(st, "hp", fb.hp, missing)
      let dmg = jsonFloat(st, "damage", fb.damage, missing)
      let armor = jsonFloat(st, "armor", fb.armor, missing)
      let mr = jsonFloat(st, "magicResist", fb.magicResist, missing)
      let aspd = jsonFloat(st, "attackSpeed", fb.attackSpeed, missing)
      let rng = jsonFloat(st, "range", fb.range, missing)
      let mana = jsonFloat(st, "mana", fb.maxMana, missing)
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
        real: missing.len == 0,
        fallbackFields: missing
      )
      if missing.len == 0: inc realCount
      else: fallbackList.add(cid)
    else:
      var fb = fallbackStats(cost)
      fb.characterId = cid
      fb.fallbackFields = @["hp", "damage", "armor", "magicResist", "attackSpeed", "range", "mana"]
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
  jRoot["source"] = %extractFilename(cdPath)
  jRoot["patch_declared"] = %patch
  jRoot["source_sha1"] = %sourceSha1
  jRoot["catalog_sha1"] = %catalogSha1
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
    ju["fallback_fields"] = %s.fallbackFields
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
  nim.add("const UnitStatsPatchDeclared* = " & patch.escape() & "\n")
  nim.add("const UnitStatsSourceSha1* = " & sourceSha1.escape() & "\n")
  nim.add("const UnitStatsCatalog*: array[NumUnits, UnitStats] = [\n")
  for i, s in allStats:
    let sep = if i + 1 < allStats.len: "," else: ""
    nim.add(&"  UnitStats(cost: {s.cost}, hp: {nimFloat(s.hp)}, damage: {nimFloat(s.damage)}, armor: {nimFloat(s.armor)}, magicResist: {nimFloat(s.magicResist)}, attackSpeed: {nimFloat(s.attackSpeed)}, range: {nimFloat(s.range)}, maxMana: {nimFloat(s.maxMana)}){sep} # {i}: {s.characterId}\n")
  nim.add("]\n")
  writeFile("src/tft_stats_real.nim", nim)
  echo "Gravado: src/tft_stats_real.nim"

when isMainModule:
  main()
