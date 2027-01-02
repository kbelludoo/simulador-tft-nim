## Offline regression tests. Compile the generator first, set TFT_STATS_GENERATOR_BIN
## to its absolute path, then compile/run this fixture.
import std/[json, os, osproc, sha1, streams, strutils, tempfiles, unittest]
import ../src/tft_types

let generatorBin = getEnv("TFT_STATS_GENERATOR_BIN")
if generatorBin.len == 0 or not fileExists(generatorBin):
  quit("Set TFT_STATS_GENERATOR_BIN to the compiled generator.")

proc run(root: string, args: seq[string]): tuple[code: int, output: string] =
  let p = startProcess(generatorBin, workingDir = root, args = args,
                       options = {poStdErrToStdOut})
  defer: p.close()
  result.output = p.outputStream.readAll()
  result.code = p.waitForExit()

proc buildCatalog(): JsonNode =
  var units = newJArray()
  # Deliberately reverse the order while preserving every ID/cost.
  for i in countdown(NumUnits - 1, 0):
    let u = UnitCatalog[i]
    units.add(%*{"character_id": u.characterId, "cost": u.cost})
  %*{"units": units}

proc sampleStats(): JsonNode =
  %*{"hp": 701.12345, "damage": 42, "armor": 30, "magicResist": 30,
     "attackSpeed": 0.7123456, "range": 2, "mana": 50}

proc createInput(): JsonNode =
  var champions = newJArray()
  let full = sampleStats()
  let partial = sampleStats()
  partial.delete("hp")
  let malformed = sampleStats()
  malformed["damage"] = %"not-a-number"
  let empty = newJObject()
  let invalid = sampleStats()
  invalid["attackSpeed"] = %(-1)
  invalid["mana"] = newJNull()
  let tiny = sampleStats()
  tiny["hp"] = %1e-50
  tiny["attackSpeed"] = %1e-50
  tiny["range"] = %1e-50
  for i, st in [full, partial, malformed, empty, invalid, tiny]:
    champions.add(%*{"apiName": UnitCatalog[i].characterId, "stats": st})
  # Duplicate exact apiName is ambiguous even if both entries have complete stats.
  for _ in 0..1:
    champions.add(%*{"apiName": UnitCatalog[6].characterId, "stats": sampleStats()})
  %*{"sets": {"19": {"champions": champions}}}

suite "Offline Set 19 attribute generator":
  test "complete/partial/malformed/empty/missing, canonical order and content digest":
    let root = createTempDir("tft_patch_generator_", "")
    defer: removeDir(root)
    createDir(root / "dados")
    createDir(root / "src")
    let catRaw = $buildCatalog()
    let sourceRaw = $createInput()
    let catPath = root / "dados/catalogo_set_real.json"
    let sourcePath = root / "input.json"
    writeFile(catPath, catRaw)
    writeFile(sourcePath, sourceRaw)
    let validArgs = @["--patch", "fixture-1", "--input", sourcePath]
    let r = run(root, validArgs)
    check r.code == 0
    let jsonPath = root / "dados/atributos_set_real.json"
    let nimPath = root / "src/tft_stats_real.nim"
    let jsonRaw = readFile(jsonPath)
    let nimRaw = readFile(nimPath)
    let j = parseJson(jsonRaw)
    check j["real_units"].getInt() == 1
    check j["total_units"].getInt() == NumUnits
    check j["patch_declared"].getStr() == "fixture-1"
    check j["source_sha1"].getStr() == $secureHash(sourceRaw)
    check j["catalog_sha1"].getStr() == $secureHash(catRaw)
    let units = j["units"]
    check units[0]["real"].getBool()
    check units[1]["fallback_fields"] == %*["hp"]
    check units[2]["fallback_fields"] == %*["damage"]
    check units[3]["fallback_fields"].len == 7
    check units[4]["fallback_fields"] == %*["attackSpeed", "mana"]
    check units[5]["fallback_fields"] == %*["hp", "attackSpeed", "range"]
    check units[6]["fallback_fields"].len == 7
    check units[7]["fallback_fields"].len == 7
    for i, u in UnitCatalog:
      check units[i]["character_id"].getStr() == u.characterId
      check units[i]["cost"].getInt() == u.cost
      check ("# " & $i & ": " & u.characterId) in nimRaw
      if i > 0: check not units[i]["real"].getBool()
    check run(root, validArgs).code == 0
    check readFile(jsonPath) == jsonRaw
    check readFile(nimPath) == nimRaw

    # Wrong or duplicate catalog IDs/costs are rejected without overwriting output.
    var badCat = buildCatalog()
    badCat["units"][0]["cost"] = %99
    writeFile(catPath, $badCat)
    check run(root, validArgs).code != 0
    badCat = buildCatalog()
    badCat["units"].add(badCat["units"][0])
    writeFile(catPath, $badCat)
    check run(root, validArgs).code != 0
    check readFile(jsonPath) == jsonRaw
    check readFile(nimPath) == nimRaw

    # No implicit HTTP fetch or mutable 'latest' fallback.
    check run(root, @[]).code != 0
    check run(root, @["--patch", "latest", "--input", sourcePath]).code != 0
