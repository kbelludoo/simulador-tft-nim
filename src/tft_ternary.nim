## Carregador e avaliador em Nim puro da julgadora ternaria (julgadora-ternaria-tft-v1).
## Desempacota 5 pesos ternarios por byte (3^5 = 243 < 256) e expoe JudgeFn*.
##
## Motor de inferencia:
##   - Em CPUs com AVX2 + BMI2 (Intel moderno / AMD Zen3+): planos de bits +1/-1
##     (75 KB para 601x512, cabem no L2) com expansao em registrador via PDEP + AVX2
##     e fastTanh vetorizado em AVX2 (zero tabela na memoria, zero branch).
##   - Fallback automatico em int8 (300 KB) para CPUs sem AVX2/BMI2 ou h % 8 != 0.

import std/[json, strutils, tables]
import tft_types
import tft_stats_real

{.emit: """
#include <stdint.h>
#if defined(__AVX2__) && defined(__BMI2__)
#include <immintrin.h>

static double tft_eval_bp_pdep_avx2(
    const uint8_t* posBytes, const uint8_t* negBytes,
    const float* b1, const float* esc1,
    const float* w2Ef0, float b2_0, int h,
    const int* fIdx, const float* fVal, int nFeat,
    float* acc
) {
    int nBytes = h >> 3;
    const __m256 zero = _mm256_setzero_ps();
    for (int i = 0; i < h; i += 8) _mm256_storeu_ps(acc + i, zero);

    for (int k = 0; k < nFeat; ++k) {
        const uint8_t* pRow = posBytes + (size_t)fIdx[k] * nBytes;
        const uint8_t* nRow = negBytes + (size_t)fIdx[k] * nBytes;
        __m256 vv = _mm256_set1_ps(fVal[k]);
        for (int bi = 0; bi < nBytes; ++bi) {
            uint64_t pm = _pdep_u64((uint64_t)pRow[bi], 0x8080808080808080ULL);
            uint64_t nm = _pdep_u64((uint64_t)nRow[bi], 0x8080808080808080ULL);
            __m128i p8 = _mm_cvtsi64_si128((long long)pm);
            __m128i n8 = _mm_cvtsi64_si128((long long)nm);
            __m256i pMask = _mm256_srai_epi32(_mm256_cvtepi8_epi32(p8), 31);
            __m256i nMask = _mm256_srai_epi32(_mm256_cvtepi8_epi32(n8), 31);
            __m256 pv = _mm256_and_ps(vv, _mm256_castsi256_ps(pMask));
            __m256 nv = _mm256_and_ps(vv, _mm256_castsi256_ps(nMask));
            __m256 cur = _mm256_loadu_ps(acc + (bi << 3));
            cur = _mm256_add_ps(cur, _mm256_sub_ps(pv, nv));
            _mm256_storeu_ps(acc + (bi << 3), cur);
        }
    }

    const __m256 vMin = _mm256_set1_ps(-3.0f);
    const __m256 vMax = _mm256_set1_ps(3.0f);
    const __m256 v27 = _mm256_set1_ps(27.0f);
    const __m256 v9 = _mm256_set1_ps(9.0f);
    __m256 sumV = _mm256_setzero_ps();
    for (int i = 0; i < h; i += 8) {
        __m256 x = _mm256_fmadd_ps(_mm256_loadu_ps(esc1 + i), _mm256_loadu_ps(acc + i), _mm256_loadu_ps(b1 + i));
        x = _mm256_max_ps(vMin, _mm256_min_ps(vMax, x));
        __m256 x2 = _mm256_mul_ps(x, x);
        __m256 th = _mm256_div_ps(_mm256_mul_ps(x, _mm256_add_ps(v27, x2)), _mm256_fmadd_ps(v9, x2, v27));
        sumV = _mm256_fmadd_ps(_mm256_loadu_ps(w2Ef0 + i), th, sumV);
    }
    float tmp[8];
    _mm256_storeu_ps(tmp, sumV);
    return (double)(b2_0 + tmp[0] + tmp[1] + tmp[2] + tmp[3] + tmp[4] + tmp[5] + tmp[6] + tmp[7]);
}
#else
static double tft_eval_bp_pdep_avx2(
    const uint8_t* posBytes, const uint8_t* negBytes,
    const float* b1, const float* esc1,
    const float* w2Ef0, float b2_0, int h,
    const int* fIdx, const float* fVal, int nFeat,
    float* acc
) {
    (void)posBytes; (void)negBytes; (void)b1; (void)esc1;
    (void)w2Ef0; (void)b2_0; (void)h; (void)fIdx; (void)fVal; (void)nFeat; (void)acc;
    return 0.0;
}
#endif

static inline float tft_fast_tanh_f(float x) {
    float xc = x < -3.0f ? -3.0f : (x > 3.0f ? 3.0f : x);
    float x2 = xc * xc;
    return xc * (27.0f + x2) / (27.0f + 9.0f * x2);
}

static double tft_eval_i8_fallback(
    const int8_t* w1T_i8,
    const float* b1, const float* esc1,
    const float* w2Ef0, float b2_0, int h,
    const int* fIdx, const float* fVal, int nFeat,
    float* acc
) {
    for (int i = 0; i < h; ++i) acc[i] = 0.0f;
    for (int k = 0; k < nFeat; ++k) {
        const int8_t* row = w1T_i8 + (size_t)fIdx[k] * h;
        float v = fVal[k];
        for (int i = 0; i < h; ++i) acc[i] += (float)row[i] * v;
    }
    float total = b2_0;
    for (int i = 0; i < h; ++i) total += w2Ef0[i] * tft_fast_tanh_f(b1[i] + esc1[i] * acc[i]);
    return (double)total;
}

static inline int tft_has_pdep_avx2(void) {
#if defined(__AVX2__) && defined(__BMI2__)
    return 1;
#else
    return 0;
#endif
}
""".}

proc cEvalBpPdepAvx2(posBytes, negBytes: ptr uint8, b1, esc1, w2Ef0: ptr float32,
                     b2_0: float32, h: cint, fIdx: ptr cint, fVal: ptr float32,
                     nFeat: cint, acc: ptr float32): float64
                     {.importc: "tft_eval_bp_pdep_avx2", nodecl.}

proc cEvalI8Fallback(w1T_i8: ptr int8, b1, esc1, w2Ef0: ptr float32,
                     b2_0: float32, h: cint, fIdx: ptr cint, fVal: ptr float32,
                     nFeat: cint, acc: ptr float32): float64
                     {.importc: "tft_eval_i8_fallback", nodecl.}

proc cHasPdepAvx2(): cint {.importc: "tft_has_pdep_avx2", nodecl.}

type
  TernaryJudge* = object
    entrada*: int
    oculto*: int
    escala1*: seq[float32]
    escala2*: array[2, float32]
    b1*: seq[float32]
    b2*: array[2, float32]
    w1*: seq[int8]       ## shape: [oculto * entrada], valores em {-1, 0, +1}
    w2*: seq[int8]       ## shape: [2 * oculto], valores em {-1, 0, +1}
    posBytes*: seq[uint8] ## plano +1 transposto [entrada * (oculto/8)] (75 KB p/ 601x512)
    negBytes*: seq[uint8] ## plano -1 transposto [entrada * (oculto/8)]
    w1T_i8*: seq[int8]    ## fallback int8 transposto [entrada * oculto]
    w2Ef0: seq[float32]   ## cabeca 0 pre-escalada [oculto]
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
    # Indices das 12 features P:* de atributos de patch / cap de tabuleiro
    idxPatchHpTotal: int
    idxPatchAdTotal: int
    idxPatchDpsTotal: int
    idxPatchEhpTotal: int
    idxPatchCustoTotal: int
    idxPatchCustoMedio: int
    idxPatchCusto4_2s: int
    idxPatchCusto5_2s: int
    idxPatchFrontline: int
    idxPatchBackline: int
    idxPatchMaxHpUnit: int
    idxPatchMaxDpsUnit: int

var gTernaryLoaded*: bool = false
var gTernaryModel*: TernaryJudge
var gEnsembleModels*: seq[TernaryJudge] = @[]
var gEnsembleSlots*: array[4, seq[TernaryJudge]]

var tlAccBuf {.threadvar.}: seq[float32]
var tlFeatIdx {.threadvar.}: seq[cint]
var tlFeatVal {.threadvar.}: seq[float32]

proc ternaryBackendName*(): string =
  if cHasPdepAvx2() != 0: "bitplanes-PDEP+AVX2" else: "int8-fallback"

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
  result.idxPatchHpTotal = lookupOrNeg1(result.vocab, "P:hp_total")
  result.idxPatchAdTotal = lookupOrNeg1(result.vocab, "P:ad_total")
  result.idxPatchDpsTotal = lookupOrNeg1(result.vocab, "P:dps_total")
  result.idxPatchEhpTotal = lookupOrNeg1(result.vocab, "P:ehp_total")
  result.idxPatchCustoTotal = lookupOrNeg1(result.vocab, "P:custo_total")
  result.idxPatchCustoMedio = lookupOrNeg1(result.vocab, "P:custo_medio")
  result.idxPatchCusto4_2s = lookupOrNeg1(result.vocab, "P:custo4_2s")
  result.idxPatchCusto5_2s = lookupOrNeg1(result.vocab, "P:custo5_2s")
  result.idxPatchFrontline = lookupOrNeg1(result.vocab, "P:frontline")
  result.idxPatchBackline = lookupOrNeg1(result.vocab, "P:backline")
  result.idxPatchMaxHpUnit = lookupOrNeg1(result.vocab, "P:max_hp_unit")
  result.idxPatchMaxDpsUnit = lookupOrNeg1(result.vocab, "P:max_dps_unit")

  # Constroi planos de bits +1/-1 transpostos [entrada * (oculto/8)] e fallback int8
  result.w1T_i8 = newSeq[int8](d * h)
  let nBytes = h shr 3
  if (h and 7) == 0:
    result.posBytes = newSeq[uint8](d * nBytes)
    result.negBytes = newSeq[uint8](d * nBytes)
  for linha in 0..<h:
    let rb = linha * d
    for col in 0..<d:
      let q = result.w1[rb + col]
      result.w1T_i8[col * h + linha] = q
      if (h and 7) == 0:
        let bi = col * nBytes + (linha shr 3)
        if q == 1'i8:
          result.posBytes[bi] = result.posBytes[bi] or uint8(1'u8 shl (linha and 7))
        elif q == -1'i8:
          result.negBytes[bi] = result.negBytes[bi] or uint8(1'u8 shl (linha and 7))

  # Pre-calcula cabeca 0 de w2 ja multiplicada por escala2[0]
  result.w2Ef0 = newSeq[float32](h)
  let sc2 = result.escala2[0]
  for linha in 0..<h:
    result.w2Ef0[linha] = result.w2[linha].float32 * sc2

proc ensureThreadBuffers(h: int) {.inline.} =
  if tlAccBuf.len != h:
    tlAccBuf = newSeq[float32](h)
  if tlFeatIdx.capacity < 64:
    tlFeatIdx = newSeqOfCap[cint](64)
    tlFeatVal = newSeqOfCap[float32](64)

proc addFeat(m: TernaryJudge, idx: int, val: float32) {.inline.} =
  if idx >= 0 and idx < m.entrada:
    tlFeatIdx.add(cint(idx))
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
  var hpTotal = 0.0'f32
  var adTotal = 0.0'f32
  var dpsTotal = 0.0'f32
  var ehpTotal = 0.0'f32
  var custoTotal = 0.0'f32
  var custoSoma = 0.0'f32
  var custo4_2s = 0.0'f32
  var custo5_2s = 0.0'f32
  var frontline = 0.0'f32
  var backline = 0.0'f32
  var maxHpUnit = 0.0'f32
  var maxDpsUnit = 0.0'f32

  for u in board.units:
    if u.unitId < 0 or u.unitId >= NumUnits:
      continue
    let star = clamp(u.star, 1, 3)
    inc nUnidades
    somaEstrelas += star
    m.addFeat(m.idxUnit[u.unitId][star], 1.0'f32)

    let a = UnitStatsCatalog[u.unitId]
    let hpMult = if star == 1: 1.0'f32 elif star == 2: 1.8'f32 else: 3.24'f32
    let adMult = if star == 1: 1.0'f32 elif star == 2: 1.5'f32 else: 2.25'f32
    let costMult = if star == 1: 1.0'f32 elif star == 2: 3.0'f32 else: 9.0'f32
    let hp = a.hp * hpMult
    let ad = a.damage * adMult
    let dps = ad * a.attackSpeed
    let ehp = hp * (1.0'f32 + (a.armor + a.magicResist) / 200.0'f32)
    hpTotal += hp
    adTotal += ad
    dpsTotal += dps
    ehpTotal += ehp
    custoTotal += a.cost.float32 * costMult
    custoSoma += a.cost.float32
    if a.cost == 4 and star >= 2: custo4_2s += 1.0'f32
    if a.cost == 5 and star >= 2: custo5_2s += 1.0'f32
    if a.range <= 2.0'f32: frontline += 1.0'f32 else: backline += 1.0'f32
    if hp > maxHpUnit: maxHpUnit = hp
    if dps > maxDpsUnit: maxDpsUnit = dps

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

  let custoMedio = if nUnidades > 0: (custoSoma / nUnidades.float32) / 5.0'f32 else: 0.0'f32
  template addNz(idx: int, v: float32) =
    if v != 0.0'f32: m.addFeat(idx, v)
  addNz(m.idxPatchHpTotal, hpTotal / 15000.0'f32)
  addNz(m.idxPatchAdTotal, adTotal / 1000.0'f32)
  addNz(m.idxPatchDpsTotal, dpsTotal / 1000.0'f32)
  addNz(m.idxPatchEhpTotal, ehpTotal / 20000.0'f32)
  addNz(m.idxPatchCustoTotal, custoTotal / 80.0'f32)
  addNz(m.idxPatchCustoMedio, custoMedio)
  addNz(m.idxPatchCusto4_2s, custo4_2s / 4.0'f32)
  addNz(m.idxPatchCusto5_2s, custo5_2s / 4.0'f32)
  addNz(m.idxPatchFrontline, frontline / 10.0'f32)
  addNz(m.idxPatchBackline, backline / 10.0'f32)
  addNz(m.idxPatchMaxHpUnit, maxHpUnit / 4000.0'f32)
  addNz(m.idxPatchMaxDpsUnit, maxDpsUnit / 250.0'f32)

proc avaliarTabuleiro*(m: TernaryJudge, board: Board): float64 =
  let h = m.oculto
  ensureThreadBuffers(h)
  extrairFeatures(m, board)

  let nFeat = cint(tlFeatIdx.len)
  let fIdxPtr = if nFeat > 0: addr tlFeatIdx[0] else: nil
  let fValPtr = if nFeat > 0: addr tlFeatVal[0] else: nil

  when defined(avx2) or true:
    if cHasPdepAvx2() != 0 and (h and 7) == 0:
      return cEvalBpPdepAvx2(
        unsafeAddr m.posBytes[0], unsafeAddr m.negBytes[0],
        unsafeAddr m.b1[0], unsafeAddr m.escala1[0],
        unsafeAddr m.w2Ef0[0], m.b2[0], cint(h),
        fIdxPtr, fValPtr, nFeat, addr tlAccBuf[0]
      )
    else:
      return cEvalI8Fallback(
        unsafeAddr m.w1T_i8[0],
        unsafeAddr m.b1[0], unsafeAddr m.escala1[0],
        unsafeAddr m.w2Ef0[0], m.b2[0], cint(h),
        fIdxPtr, fValPtr, nFeat, addr tlAccBuf[0]
      )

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

proc ativarEnsembleSlot*(slot: int, caminhos: seq[string]) =
  doAssert slot >= 0 and slot < 4, "Slot deve estar em 0..3."
  doAssert caminhos.len > 0, "Lista de pesos vazia para slot."
  gEnsembleSlots[slot] = newSeq[TernaryJudge](caminhos.len)
  for i, p in caminhos:
    gEnsembleSlots[slot][i] = carregarJulgadoraTernaria(p)

proc evalSlot(slot: int, board: Board): float64 {.inline.} =
  {.gcsafe.}:
    let n = gEnsembleSlots[slot].len
    doAssert n > 0, "Slot ternario nao carregado: " & $slot
    var soma = 0.0
    for i in 0..<n:
      soma += avaliarTabuleiro(gEnsembleSlots[slot][i], board)
    soma / n.float64

proc forcaTernariaSlot0*(board: Board): float64 {.nimcall.} = evalSlot(0, board)
proc forcaTernariaSlot1*(board: Board): float64 {.nimcall.} = evalSlot(1, board)
proc forcaTernariaSlot2*(board: Board): float64 {.nimcall.} = evalSlot(2, board)
proc forcaTernariaSlot3*(board: Board): float64 {.nimcall.} = evalSlot(3, board)
