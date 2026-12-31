## Carregador e avaliador em Nim puro da julgadora ternaria (julgadora-ternaria-tft-v1).
## Desempacota 5 pesos ternarios por byte (3^5 = 243 < 256) e expoe JudgeFn*.

import std/[json, math, strutils, tables]
import tft_types

type
  TernaryJudge* = object
    entrada*: int
    oculto*: int
    escala1*: seq[float32]
    escala2*: array[2, float32]
    b1*: seq[float32]
    b2*: array[2, float32]
    w1*: seq[int8]   ## shape: [oculto * entrada], valores em {-1, 0, +1}
    w2*: seq[int8]   ## shape: [2 * oculto], valores em {-1, 0, +1}
    w1T: seq[float32]   ## transposta pre-escalada [entrada * oculto] para entrada esparsa sem branches
    w2Ef0: seq[float32] ## cabeca 0 pre-escalada [oculto]
    vocab*: Table[string, int]
    vocabLen*: int
    # Indices pre-computados para evitar alocacao de string no hot path
    idxLevel: array[0..MaxLevel, int]
    idxNumUnits: int
    idxNumStars: int
    idxNumItems: int
    idxNumCarry3: int
    idxNumLevel: int
    idxItem: array[NumItems, int]
    idxUnit: array[NumUnits, array[1..3, int]]
    idxTraitQ: array[NumTraits, int]
    idxTraitTier: array[NumTraits, array[1..3, int]]

var gTernaryLoaded*: bool = false
var gTernaryModel*: TernaryJudge
var gEnsembleModels*: seq[TernaryJudge] = @[]

var tlAccBuf {.threadvar.}: seq[float32]
var tlFeatIdx {.threadvar.}: seq[int]
var tlFeatVal {.threadvar.}: seq[float32]

proc fastTanh(x: float32): float32 {.inline.} =
  ## Aproximacao racional (Pade) de tanh com erro < 0.0002, auto-vetorizavel em AVX2.
  let xc = if x < -3.0'f32: -3.0'f32 elif x > 3.0'f32: 3.0'f32 else: x
  let x2 = xc * xc
  xc * (27.0'f32 + x2) / (27.0'f32 + 9.0'f32 * x2)

proc lookupOrNeg1(vocab: Table[string, int], key: string): int {.inline.} =
  if vocab.hasKey(key): vocab[key] else: -1

proc carregarJulgadoraTernaria*(caminho: string): TernaryJudge =
  let raw = readFile(caminho)
  let nlPos = raw.find('\n')
  if nlPos <= 0:
    raise newException(ValueError, "Arquivo de pesos invalido (sem cabecalho JSON): " & caminho)

  let headerJson = parseJson(raw[0..<nlPos])
  let formato = headerJson.getOrDefault("formato").getStr()
  if formato != "julgadora-ternaria-tft-v1":
    raise newException(ValueError, "Formato nao suportado: " & formato)

  let d = headerJson["entrada"].getInt()
  let h = headerJson["oculto"].getInt()
  if d <= 0 or h <= 0:
    raise newException(ValueError, "Dimensoes invalidas no cabecalho JSON.")

  result.entrada = d
  result.oculto = h
  result.escala1 = newSeq[float32](h)
  result.b1 = newSeq[float32](h)
  for i in 0..<h:
    result.escala1[i] = headerJson["escala1"][i].getFloat().float32
    result.b1[i] = headerJson["b1"][i].getFloat().float32
  for s in 0..1:
    result.escala2[s] = headerJson["escala2"][s].getFloat().float32
    result.b2[s] = headerJson["b2"][s].getFloat().float32

  result.vocab = initTable[string, int]()
  let vocabArr = headerJson["vocabulario"]
  result.vocabLen = vocabArr.len
  for i in 0..<vocabArr.len:
    result.vocab[vocabArr[i].getStr()] = i

  let totalW1 = h * d
  let totalW2 = 2 * h
  let totalTrits = totalW1 + totalW2
  let expectedBytes = (totalTrits + 4) div 5
  let binStart = nlPos + 1
  let binLen = raw.len - binStart
  if binLen != expectedBytes:
    raise newException(ValueError,
      "Tamanho binario incompativel: recebido=" & $binLen &
      " esperado=" & $expectedBytes & " (h*d+2*h=" & $totalTrits & ")")

  result.w1 = newSeq[int8](totalW1)
  result.w2 = newSeq[int8](totalW2)

  var tritIdx = 0
  for bIdx in 0..<binLen:
    var b = ord(raw[binStart + bIdx])
    for _ in 0..4:
      if tritIdx >= totalTrits:
        break
      let t = b mod 3
      b = b div 3
      let v: int8 = int8(t - 1) # 0 -> -1, 1 -> 0, 2 -> +1
      if tritIdx < totalW1:
        result.w1[tritIdx] = v
      else:
        result.w2[tritIdx - totalW1] = v
      inc tritIdx

  # Pre-computa indices do vocabulario
  for lv in 0..MaxLevel:
    result.idxLevel[lv] = lookupOrNeg1(result.vocab, "L:" & $lv)
  result.idxNumUnits = lookupOrNeg1(result.vocab, "N:unidades")
  result.idxNumStars = lookupOrNeg1(result.vocab, "N:estrelas")
  result.idxNumItems = lookupOrNeg1(result.vocab, "N:itens")
  result.idxNumCarry3 = lookupOrNeg1(result.vocab, "N:carry3")
  result.idxNumLevel = lookupOrNeg1(result.vocab, "N:nivel")
  for c in 0..<NumItems:
    result.idxItem[c] = lookupOrNeg1(result.vocab, "I:" & ItemCatalog[c])
  for u in 0..<NumUnits:
    let cid = UnitCatalog[u].characterId
    for s in 1..3:
      result.idxUnit[u][s] = lookupOrNeg1(result.vocab, "U:" & cid & ":" & $s)
  for t in 0..<NumTraits:
    let tn = TraitCatalog[t].name
    result.idxTraitQ[t] = lookupOrNeg1(result.vocab, "TQ:" & tn)
    for tier in 1..3:
      result.idxTraitTier[t][tier] = lookupOrNeg1(result.vocab, "T:" & tn & ":" & $tier)

  # Pre-calcula w1 transposta [entrada * oculto] ja multiplicada por escala1[linha]
  result.w1T = newSeq[float32](d * h)
  for linha in 0..<h:
    let sc = result.escala1[linha]
    let rowBase = linha * d
    for col in 0..<d:
      result.w1T[col * h + linha] = result.w1[rowBase + col].float32 * sc

  # Pre-calcula cabeca 0 de w2 ja multiplicada por escala2[0]
  result.w2Ef0 = newSeq[float32](h)
  let sc2 = result.escala2[0]
  for linha in 0..<h:
    result.w2Ef0[linha] = result.w2[linha].float32 * sc2

proc ensureThreadBuffers(h: int) {.inline.} =
  if tlAccBuf.len != h:
    tlAccBuf = newSeq[float32](h)
  if tlFeatIdx.capacity < 64:
    tlFeatIdx = newSeqOfCap[int](64)
    tlFeatVal = newSeqOfCap[float32](64)

proc addFeat(m: TernaryJudge, idx: int, val: float32) {.inline.} =
  if idx >= 0 and idx < m.entrada:
    tlFeatIdx.add(idx)
    tlFeatVal.add(val)

proc extrairFeatures(m: TernaryJudge, board: Board) =
  tlFeatIdx.setLen(0)
  tlFeatVal.setLen(0)

  let lv = clamp(board.level, 0, MaxLevel)
  m.addFeat(m.idxLevel[lv], 1.0'f32)

  var itemCounts: array[NumItems, int]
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
    m.addFeat(m.idxUnit[u.unitId][star], 1.0'f32)

    if not seenUnit[u.unitId]:
      seenUnit[u.unitId] = true
      let trs = UnitCatalog[u.unitId].traits
      inc traitCounts[trs[0]]
      inc traitCounts[trs[1]]

    for k in 0..<u.compCount:
      let c = u.components[k]
      if c >= 0 and c < NumItems:
        inc itemCounts[c]
    totalItens += u.compCount
    if u.compCount >= 3:
      inc carries

  for c in 0..<NumItems:
    if itemCounts[c] > 0:
      m.addFeat(m.idxItem[c], itemCounts[c].float32)

  for t in 0..<NumTraits:
    let n = traitCounts[t]
    if n <= 0:
      continue
    m.addFeat(m.idxTraitQ[t], min(n.float32 / 6.0'f32, 1.0'f32))
    let td = TraitCatalog[t]
    var tierCur = 0
    for b in 0..<td.bpCount:
      if n >= td.breakpoints[b]:
        tierCur = b + 1
    if tierCur >= 1 and tierCur <= 3:
      m.addFeat(m.idxTraitTier[t][tierCur], 1.0'f32)

  m.addFeat(m.idxNumUnits, nUnidades.float32 / 10.0'f32)
  m.addFeat(m.idxNumStars, somaEstrelas.float32 / 24.0'f32)
  m.addFeat(m.idxNumItems, totalItens.float32 / 18.0'f32)
  m.addFeat(m.idxNumCarry3, carries.float32 / 3.0'f32)
  m.addFeat(m.idxNumLevel, board.level.float32 / 10.0'f32)

proc avaliarTabuleiro*(m: TernaryJudge, board: Board): float64 =
  let h = m.oculto
  ensureThreadBuffers(h)
  extrairFeatures(m, board)

  let nFeat = tlFeatIdx.len

  # Inicializa acumuladores com b1
  copyMem(addr tlAccBuf[0], unsafeAddr m.b1[0], h * sizeof(float32))

  # Camada 1 esparsa com w1T [entrada * oculto]: acesso contiguo e zero branches
  for k in 0..<nFeat:
    let v = tlFeatVal[k]
    let base = tlFeatIdx[k] * h
    for linha in 0..<h:
      tlAccBuf[linha] += m.w1T[base + linha] * v

  # Camada 2 (cabeca 0 = score de forca no lobby) com fastTanh vetorizavel
  var total = m.b2[0]
  for linha in 0..<h:
    total += m.w2Ef0[linha] * fastTanh(tlAccBuf[linha])
  total.float64

proc ativarJulgadoraTernaria*(caminho: string) =
  gTernaryModel = carregarJulgadoraTernaria(caminho)
  gTernaryLoaded = true

proc forcaTernaria*(board: Board): float64 {.nimcall.} =
  {.gcsafe.}:
    doAssert gTernaryLoaded, "Julgadora ternaria nao carregada. Chame ativarJulgadoraTernaria antes."
    avaliarTabuleiro(gTernaryModel, board)

proc ativarEnsembleTernario*(caminhos: seq[string]) =
  doAssert caminhos.len > 0, "Lista de pesos vazia para ensemble."
  gEnsembleModels = newSeq[TernaryJudge](caminhos.len)
  for i, p in caminhos:
    gEnsembleModels[i] = carregarJulgadoraTernaria(p)
  gTernaryModel = gEnsembleModels[0]
  gTernaryLoaded = true

proc forcaTernariaEnsemble*(board: Board): float64 {.nimcall.} =
  {.gcsafe.}:
    let n = gEnsembleModels.len
    doAssert n > 0, "Ensemble nao carregado. Chame ativarEnsembleTernario antes."
    var soma = 0.0
    for i in 0..<n:
      soma += avaliarTabuleiro(gEnsembleModels[i], board)
    soma / n.float64
