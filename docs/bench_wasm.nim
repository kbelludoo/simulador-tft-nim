## Benchmark da julgadora ternaria 512 e simulador completo para WebAssembly (Nim -> C -> Emscripten).
## Reusa src/tft_types.nim, src/tft_judge.nim e src/tft_engine.nim sem altera-los.

import std/[json, math, tables]
import ../src/[tft_types, tft_engine]

when defined(emscripten):
  proc emGetNow(): float64 {.importc: "emscripten_get_now", header: "<emscripten.h>".}
  proc nowMs(): float64 {.inline.} = emGetNow()
else:
  import std/[monotimes, times]
  proc nowMs(): float64 {.inline.} =
    inMicroseconds(getMonoTime()).float64 / 1000.0

type
  WasmTernaryModel = object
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

var gWasm: WasmTernaryModel
var gLastJson: string = ""

proc lookupOrNeg1(vocab: Table[string, int], key: string): int {.inline.} =
  if vocab.hasKey(key): vocab[key] else: -1

proc addFeat(idx: int, val: float32) {.inline.} =
  if idx >= 0 and idx < gWasm.entrada:
    gWasm.featIdx.add(idx)
    gWasm.featVal.add(val)

proc extrairFeatures(board: Board) =
  gWasm.featIdx.setLen(0)
  gWasm.featVal.setLen(0)

  let lv = clamp(board.level, 0, MaxLevel)
  addFeat(gWasm.idxLevel[lv], 1.0'f32)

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
    addFeat(gWasm.idxUnit[u.unitId][star], 1.0'f32)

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
      addFeat(gWasm.idxComp[c], compCounts[c].float32)

  for t in 0..<NumTraits:
    let n = traitCounts[t]
    if n <= 0:
      continue
    addFeat(gWasm.idxTraitQ[t], min(n.float32 / 6.0'f32, 1.0'f32))
    let td = TraitCatalog[t]
    var tierCur = 0
    for b in 0..<td.bpCount:
      if n >= td.breakpoints[b]:
        tierCur = b + 1
    if tierCur >= 1 and tierCur <= 3:
      addFeat(gWasm.idxTraitTier[t][tierCur], 1.0'f32)

  addFeat(gWasm.idxNumUnits, nUnidades.float32 / 10.0'f32)
  addFeat(gWasm.idxNumStars, somaEstrelas.float32 / 24.0'f32)
  addFeat(gWasm.idxNumItems, totalItens.float32 / 18.0'f32)
  addFeat(gWasm.idxNumCarry3, carries.float32 / 3.0'f32)
  addFeat(gWasm.idxNumLevel, board.level.float32 / 10.0'f32)

proc forcaTernariaWasm*(board: Board): float64 {.nimcall.} =
  extrairFeatures(board)
  let h = gWasm.oculto
  let nFeat = gWasm.featIdx.len

  copyMem(addr gWasm.accBuf[0], addr gWasm.b1[0], h * sizeof(float32))

  for k in 0..<nFeat:
    let v = gWasm.featVal[k]
    let base = gWasm.featIdx[k] * h
    for linha in 0..<h:
      gWasm.accBuf[linha] += gWasm.w1T[base + linha] * v

  var total = gWasm.b2[0]
  for linha in 0..<h:
    total += gWasm.w2Ef0[linha] * tanh(gWasm.accBuf[linha].float64).float32
  total.float64

proc makeSampleBoards(): array[8, Board] =
  for b in 0..7:
    let lv = 5 + (b mod 5)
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

proc wasm_init_weights*(headerPtr: cstring, binPtr: ptr UncheckedArray[uint8],
                        binLen: cint, totalBytes: cint): cstring {.exportc, cdecl.} =
  try:
    let hj = parseJson($headerPtr)
    let formato = hj.getOrDefault("formato").getStr()
    if formato != "julgadora-ternaria-tft-v1":
      gLastJson = $(%*{"ok": false, "erro": "Formato nao suportado: " & formato})
      return gLastJson.cstring

    let d = hj["entrada"].getInt()
    let h = hj["oculto"].getInt()
    var escala1 = newSeq[float32](h)
    gWasm.b1 = newSeq[float32](h)
    for i in 0..<h:
      escala1[i] = hj["escala1"][i].getFloat().float32
      gWasm.b1[i] = hj["b1"][i].getFloat().float32
    let escala2_0 = hj["escala2"][0].getFloat().float32
    gWasm.b2[0] = hj["b2"][0].getFloat().float32
    gWasm.b2[1] = hj["b2"][1].getFloat().float32

    gWasm.vocab = initTable[string, int]()
    let vocabArr = hj["vocabulario"]
    for i in 0..<vocabArr.len:
      gWasm.vocab[vocabArr[i].getStr()] = i

    let totalW1 = h * d
    let totalTrits = totalW1 + 2 * h
    let expectedBytes = (totalTrits + 4) div 5
    if int(binLen) != expectedBytes:
      gLastJson = $(%*{"ok": false, "erro": "Tamanho binario incompativel"})
      return gLastJson.cstring

    gWasm.entrada = d
    gWasm.oculto = h
    gWasm.fileBytes = int(totalBytes)
    gWasm.w1T = newSeq[float32](d * h)
    gWasm.w2Ef0 = newSeq[float32](h)

    var tritIdx = 0
    for bi in 0..<int(binLen):
      var b = int(binPtr[bi])
      for _ in 0..4:
        if tritIdx >= totalTrits:
          break
        let t = b mod 3
        b = b div 3
        let v = float32(t - 1)
        if tritIdx < totalW1:
          let linha = tritIdx div d
          let col = tritIdx mod d
          gWasm.w1T[col * h + linha] = v * escala1[linha]
        elif tritIdx - totalW1 < h:
          let linha = tritIdx - totalW1
          gWasm.w2Ef0[linha] = v * escala2_0
        inc tritIdx

    for lv in 0..MaxLevel:
      gWasm.idxLevel[lv] = lookupOrNeg1(gWasm.vocab, "L:" & $lv)
    gWasm.idxNumUnits = lookupOrNeg1(gWasm.vocab, "N:unidades")
    gWasm.idxNumStars = lookupOrNeg1(gWasm.vocab, "N:estrelas")
    gWasm.idxNumItems = lookupOrNeg1(gWasm.vocab, "N:itens")
    gWasm.idxNumCarry3 = lookupOrNeg1(gWasm.vocab, "N:carry3")
    gWasm.idxNumLevel = lookupOrNeg1(gWasm.vocab, "N:nivel")
    for c in 0..<NumComponents:
      gWasm.idxComp[c] = lookupOrNeg1(gWasm.vocab, "I:" & ComponentCatalog[c])
    for u in 0..<NumUnits:
      let cid = UnitCatalog[u].characterId
      for s in 1..3:
        gWasm.idxUnit[u][s] = lookupOrNeg1(gWasm.vocab, "U:" & cid & ":" & $s)
    for t in 0..<NumTraits:
      let tn = TraitCatalog[t].name
      gWasm.idxTraitQ[t] = lookupOrNeg1(gWasm.vocab, "TQ:" & tn)
      for tier in 1..3:
        gWasm.idxTraitTier[t][tier] = lookupOrNeg1(gWasm.vocab, "T:" & tn & ":" & $tier)

    gWasm.accBuf = newSeq[float32](h)
    gWasm.featIdx = newSeqOfCap[int](64)
    gWasm.featVal = newSeqOfCap[float32](64)
    gWasm.loaded = true

    gLastJson = $(%*{
      "ok": true,
      "formato": formato,
      "entrada": d,
      "oculto": h,
      "bytes": int(totalBytes),
      "vocab": vocabArr.len
    })
  except CatchableError as e:
    gLastJson = $(%*{"ok": false, "erro": e.msg})
  gLastJson.cstring

proc wasm_bench_judge*(n: cint): cstring {.exportc, cdecl.} =
  if not gWasm.loaded:
    gLastJson = $(%*{"ok": false, "erro": "Pesos nao carregados"})
    return gLastJson.cstring
  let boards = makeSampleBoards()
  var sink = 0.0
  for i in 0..<200:
    sink += forcaTernariaWasm(boards[i and 7])
  sink = 0.0

  let t0 = nowMs()
  let count = int(n)
  for i in 0..<count:
    sink += forcaTernariaWasm(boards[i and 7])
  let elapsedMs = max(nowMs() - t0, 0.001)
  let avalPorSeg = (count.float64 / elapsedMs) * 1000.0
  let usPorAval = (elapsedMs * 1000.0) / count.float64

  gLastJson = $(%*{
    "ok": true,
    "avaliacoes": count,
    "tempoMs": elapsedMs,
    "avalPorSeg": avalPorSeg,
    "usPorAval": usPorAval,
    "checksum": sink,
    "entrada": gWasm.entrada,
    "oculto": gWasm.oculto
  })
  gLastJson.cstring

proc wasm_bench_sim*(nPartidas: cint, semente: cint): cstring {.exportc, cdecl.} =
  if not gWasm.loaded:
    gLastJson = $(%*{"ok": false, "erro": "Pesos nao carregados"})
    return gLastJson.cstring
  let t0 = nowMs()
  var validas = 0
  var totalRodadas = 0
  let count = int(nPartidas)
  let seedU64 = uint64(max(int(semente), 1))
  for idx in 1..count:
    let res = simulateMatch(seedU64, idx, forcaTernariaWasm)
    if placementsValid(res):
      inc validas
    totalRodadas += res.rounds
  let elapsedMs = max(nowMs() - t0, 0.001)
  let partidasPorMin = (count.float64 / (elapsedMs / 1000.0)) * 60.0
  gLastJson = $(%*{
    "ok": true,
    "partidas": count,
    "validas": validas,
    "tempoMs": elapsedMs,
    "partidasPorMin": partidasPorMin,
    "mediaRodadas": totalRodadas.float64 / count.float64
  })
  gLastJson.cstring
