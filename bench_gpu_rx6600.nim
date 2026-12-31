## Benchmark em lote da julgadora ternaria 512 na GPU AMD RX 6600 via OpenCL.
## Reusa opencl_wrapper.nim de "D:\projetos\usar a placa como um sistema proprio".

import src/gpu/opencl_wrapper
import std/[monotimes, times, strutils, tables]
import src/[tft_types, tft_ternary]

const
  WgSize = 64
  NumBoards = 50_000
  PesosPath = "pesos/pesos_ternario_512.bin"
  KernelPath = "kernels/tft_ternary_batch.cl"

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

proc lookupOrNeg1(vocab: Table[string, int], key: string): int {.inline.} =
  if vocab.hasKey(key): vocab[key] else: -1

proc encodeBoardSparse(m: TernaryJudge, board: Board,
                       outIdx: var seq[int32], outVal: var seq[float32]): int =
  let startLen = outIdx.len
  template pushF(idx: int, val: float32) =
    if idx >= 0 and idx < m.entrada:
      outIdx.add(int32(idx))
      outVal.add(val)

  let lv = clamp(board.level, 0, MaxLevel)
  pushF(lookupOrNeg1(m.vocab, "L:" & $lv), 1.0'f32)

  var compCounts: array[NumComponents, int]
  var seenUnit: array[NumUnits, bool]
  var traitCounts: array[NumTraits, int]
  var nUnidades = 0
  var somaEstrelas = 0
  var totalItens = 0
  var carries = 0

  for u in board.units:
    if u.unitId < 0 or u.unitId >= NumUnits: continue
    let star = clamp(u.star, 1, 3)
    inc nUnidades
    somaEstrelas += star
    pushF(lookupOrNeg1(m.vocab, "U:" & UnitCatalog[u.unitId].characterId & ":" & $star), 1.0'f32)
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
      pushF(lookupOrNeg1(m.vocab, "I:" & ComponentCatalog[c]), compCounts[c].float32)

  for t in 0..<NumTraits:
    let n = traitCounts[t]
    if n <= 0: continue
    pushF(lookupOrNeg1(m.vocab, "TQ:" & TraitCatalog[t].name), min(n.float32 / 6.0'f32, 1.0'f32))
    let td = TraitCatalog[t]
    var tierCur = 0
    for b in 0..<td.bpCount:
      if n >= td.breakpoints[b]:
        tierCur = b + 1
    if tierCur >= 1 and tierCur <= 3:
      pushF(lookupOrNeg1(m.vocab, "T:" & td.name & ":" & $tierCur), 1.0'f32)

  pushF(lookupOrNeg1(m.vocab, "N:unidades"), nUnidades.float32 / 10.0'f32)
  pushF(lookupOrNeg1(m.vocab, "N:estrelas"), somaEstrelas.float32 / 24.0'f32)
  pushF(lookupOrNeg1(m.vocab, "N:itens"), totalItens.float32 / 18.0'f32)
  pushF(lookupOrNeg1(m.vocab, "N:carry3"), carries.float32 / 3.0'f32)
  pushF(lookupOrNeg1(m.vocab, "N:nivel"), board.level.float32 / 10.0'f32)

  outIdx.len - startLen

proc main() =
  ativarJulgadoraTernaria(PesosPath)
  let d = gTernaryModel.entrada
  let h = gTernaryModel.oculto

  # Monta w1T pre-escalada [d * h] e w2Ef0 [h]
  var w1T = newSeq[float32](d * h)
  for linha in 0..<h:
    let sc = gTernaryModel.escala1[linha]
    let rowBase = linha * d
    for col in 0..<d:
      w1T[col * h + linha] = gTernaryModel.w1[rowBase + col].float32 * sc
  var w2Ef0 = newSeq[float32](h)
  let sc2 = gTernaryModel.escala2[0]
  for linha in 0..<h:
    w2Ef0[linha] = gTernaryModel.w2[linha].float32 * sc2
  let b2_0 = gTernaryModel.b2[0]

  # Prepara lote esparso de 50.000 tabuleiros variados (8 modelos ciclicos)
  let sampleBoards = makeSampleBoards()
  var tplIdx: array[8, seq[int32]]
  var tplVal: array[8, seq[float32]]
  for i in 0..7:
    discard encodeBoardSparse(gTernaryModel, sampleBoards[i], tplIdx[i], tplVal[i])

  var featOffsets = newSeq[int32](NumBoards)
  var featCounts = newSeq[int32](NumBoards)
  var featIdx = newSeqOfCap[int32](NumBoards * 32)
  var featVal = newSeqOfCap[float32](NumBoards * 32)
  for i in 0..<NumBoards:
    let t = i and 7
    featOffsets[i] = int32(featIdx.len)
    featCounts[i] = int32(tplIdx[t].len)
    for k in 0..<tplIdx[t].len:
      featIdx.add(tplIdx[t][k])
      featVal.add(tplVal[t][k])

  # Referencia CPU (1 thread, mesmo lote de 8 tabuleiros ciclicos)
  var cpuSink = 0.0
  for i in 0..<100:
    cpuSink += forcaTernaria(sampleBoards[i and 7])
  cpuSink = 0.0
  let tCpu0 = getMonoTime()
  for i in 0..<NumBoards:
    cpuSink += forcaTernaria(sampleBoards[i and 7])
  let cpuMs = inMicroseconds(getMonoTime() - tCpu0).float64 / 1000.0
  let cpuEps = (NumBoards.float64 / cpuMs) * 1000.0

  # Inicializa OpenCL
  if not initOpenCL():
    quit("OpenCL.dll nao encontrada.")

  var platform: cl_platform_id
  var numPlatforms: cl_uint
  if clGetPlatformIDs(1, addr platform, addr numPlatforms) != CL_SUCCESS or numPlatforms == 0:
    quit("Nenhuma plataforma OpenCL encontrada.")

  var device: cl_device_id
  var numDevices: cl_uint
  if clGetDeviceIDs(platform, CL_DEVICE_TYPE_GPU, 1, addr device, addr numDevices) != CL_SUCCESS or numDevices == 0:
    quit("Nenhuma GPU OpenCL encontrada.")

  var devNameBuf = newSeq[char](256)
  var nameLen: csize_t = 0
  discard clGetDeviceInfo(device, CL_DEVICE_NAME, 256, addr devNameBuf[0], addr nameLen)
  let devName = $cast[cstring](addr devNameBuf[0])

  var err: cl_int
  let context = clCreateContext(nil, 1, addr device, nil, nil, addr err)
  if err != CL_SUCCESS: quit("Erro clCreateContext: " & $err)
  defer: discard clReleaseContext(context)

  let queue = clCreateCommandQueue(context, device, CL_QUEUE_PROFILING_ENABLE, addr err)
  if err != CL_SUCCESS: quit("Erro clCreateCommandQueue: " & $err)
  defer: discard clReleaseCommandQueue(queue)

  let clSrc = readFile(KernelPath)
  var cSrc = clSrc.cstring
  var srcLen = csize_t(clSrc.len)
  let program = clCreateProgramWithSource(context, 1, cast[cstringArray](addr cSrc), addr srcLen, addr err)
  if err != CL_SUCCESS: quit("Erro clCreateProgramWithSource: " & $err)
  defer: discard clReleaseProgram(program)

  err = clBuildProgram(program, 1, addr device, "-cl-fast-relaxed-math", nil, nil)
  if err != CL_SUCCESS:
    var logBuf = newSeq[char](8192)
    var logLen: csize_t = 0
    discard clGetProgramBuildInfo(program, device, CL_PROGRAM_BUILD_LOG, 8192, addr logBuf[0], addr logLen)
    quit("Erro clBuildProgram:\n" & $cast[cstring](addr logBuf[0]))

  let kernel = clCreateKernel(program, "eval_tft_batch", addr err)
  if err != CL_SUCCESS: quit("Erro clCreateKernel: " & $err)
  defer: discard clReleaseKernel(kernel)

  # Sobe pesos uma unica vez para a VRAM
  let bufW1T = clCreateBuffer(context, CL_MEM_READ_ONLY or CL_MEM_COPY_HOST_PTR, csize_t(w1T.len * 4), addr w1T[0], addr err)
  let bufB1  = clCreateBuffer(context, CL_MEM_READ_ONLY or CL_MEM_COPY_HOST_PTR, csize_t(gTernaryModel.b1.len * 4), unsafeAddr gTernaryModel.b1[0], addr err)
  let bufW2  = clCreateBuffer(context, CL_MEM_READ_ONLY or CL_MEM_COPY_HOST_PTR, csize_t(w2Ef0.len * 4), addr w2Ef0[0], addr err)
  defer:
    discard clReleaseMemObject(bufW1T)
    discard clReleaseMemObject(bufB1)
    discard clReleaseMemObject(bufW2)

  # Buffers de lote
  let bufOff = clCreateBuffer(context, CL_MEM_READ_ONLY, csize_t(featOffsets.len * 4), nil, addr err)
  let bufCnt = clCreateBuffer(context, CL_MEM_READ_ONLY, csize_t(featCounts.len * 4), nil, addr err)
  let bufIdx = clCreateBuffer(context, CL_MEM_READ_ONLY, csize_t(featIdx.len * 4), nil, addr err)
  let bufVal = clCreateBuffer(context, CL_MEM_READ_ONLY, csize_t(featVal.len * 4), nil, addr err)
  let bufOut = clCreateBuffer(context, CL_MEM_WRITE_ONLY, csize_t(NumBoards * 4), nil, addr err)
  defer:
    discard clReleaseMemObject(bufOff)
    discard clReleaseMemObject(bufCnt)
    discard clReleaseMemObject(bufIdx)
    discard clReleaseMemObject(bufVal)
    discard clReleaseMemObject(bufOut)

  var outScores = newSeq[float32](NumBoards)
  var dArg = int32(d)
  var hArg = int32(h)
  var nArg = int32(NumBoards)
  var b2Arg = b2_0

  discard clSetKernelArg(kernel, 0, csize_t(sizeof(cl_mem)), unsafeAddr bufW1T)
  discard clSetKernelArg(kernel, 1, csize_t(sizeof(cl_mem)), unsafeAddr bufB1)
  discard clSetKernelArg(kernel, 2, csize_t(sizeof(cl_mem)), unsafeAddr bufW2)
  discard clSetKernelArg(kernel, 3, csize_t(sizeof(float32)), addr b2Arg)
  discard clSetKernelArg(kernel, 4, csize_t(sizeof(int32)), addr dArg)
  discard clSetKernelArg(kernel, 5, csize_t(sizeof(int32)), addr hArg)
  discard clSetKernelArg(kernel, 6, csize_t(sizeof(int32)), addr nArg)
  discard clSetKernelArg(kernel, 7, csize_t(sizeof(cl_mem)), unsafeAddr bufOff)
  discard clSetKernelArg(kernel, 8, csize_t(sizeof(cl_mem)), unsafeAddr bufCnt)
  discard clSetKernelArg(kernel, 9, csize_t(sizeof(cl_mem)), unsafeAddr bufIdx)
  discard clSetKernelArg(kernel, 10, csize_t(sizeof(cl_mem)), unsafeAddr bufVal)
  discard clSetKernelArg(kernel, 11, csize_t(sizeof(cl_mem)), unsafeAddr bufOut)

  var globalSize = csize_t(NumBoards * WgSize)
  var localSize = csize_t(WgSize)

  # Warm-up
  discard clEnqueueWriteBuffer(queue, bufOff, 1, 0, csize_t(featOffsets.len * 4), addr featOffsets[0], 0, nil, nil)
  discard clEnqueueWriteBuffer(queue, bufCnt, 1, 0, csize_t(featCounts.len * 4), addr featCounts[0], 0, nil, nil)
  discard clEnqueueWriteBuffer(queue, bufIdx, 1, 0, csize_t(featIdx.len * 4), addr featIdx[0], 0, nil, nil)
  discard clEnqueueWriteBuffer(queue, bufVal, 1, 0, csize_t(featVal.len * 4), addr featVal[0], 0, nil, nil)
  discard clEnqueueNDRangeKernel(queue, kernel, 1, nil, addr globalSize, addr localSize, 0, nil, nil)
  discard clFinish(queue)

  # Medicao 1: fim-a-fim (upload + kernel + download)
  let tE2e0 = getMonoTime()
  discard clEnqueueWriteBuffer(queue, bufOff, 0, 0, csize_t(featOffsets.len * 4), addr featOffsets[0], 0, nil, nil)
  discard clEnqueueWriteBuffer(queue, bufCnt, 0, 0, csize_t(featCounts.len * 4), addr featCounts[0], 0, nil, nil)
  discard clEnqueueWriteBuffer(queue, bufIdx, 0, 0, csize_t(featIdx.len * 4), addr featIdx[0], 0, nil, nil)
  discard clEnqueueWriteBuffer(queue, bufVal, 0, 0, csize_t(featVal.len * 4), addr featVal[0], 0, nil, nil)
  var evKernel: cl_event
  err = clEnqueueNDRangeKernel(queue, kernel, 1, nil, addr globalSize, addr localSize, 0, nil, addr evKernel)
  if err != CL_SUCCESS: quit("Erro clEnqueueNDRangeKernel: " & $err)
  discard clEnqueueReadBuffer(queue, bufOut, 1, 0, csize_t(outScores.len * 4), addr outScores[0], 0, nil, nil)
  let e2eMs = inMicroseconds(getMonoTime() - tE2e0).float64 / 1000.0
  let e2eEps = (NumBoards.float64 / e2eMs) * 1000.0

  var tStart, tEnd: cl_ulong
  discard clGetEventProfilingInfo(evKernel, CL_PROFILING_COMMAND_START, csize_t(sizeof(cl_ulong)), addr tStart, nil)
  discard clGetEventProfilingInfo(evKernel, CL_PROFILING_COMMAND_END, csize_t(sizeof(cl_ulong)), addr tEnd, nil)
  discard clReleaseEvent(evKernel)
  let kernelMs = (tEnd - tStart).float64 / 1_000_000.0
  let kernelEps = (NumBoards.float64 / kernelMs) * 1000.0

  var gpuSink = 0.0
  for v in outScores:
    gpuSink += v.float64

  echo "GPU: ", devName
  echo "Arquitetura: ", d, "x", h, " | Lote: ", NumBoards, " tabuleiros | Total features: ", featIdx.len
  echo "CPU (1 thread, fastTanh): ", formatFloat(cpuMs, ffDecimal, 2), " ms | ", formatFloat(cpuEps, ffDecimal, 0), " aval/s | checksum=", formatFloat(cpuSink, ffDecimal, 4)
  echo "GPU kernel puro:          ", formatFloat(kernelMs, ffDecimal, 2), " ms | ", formatFloat(kernelEps, ffDecimal, 0), " aval/s | speedup=", formatFloat(kernelEps / cpuEps, ffDecimal, 2), "x"
  echo "GPU fim-a-fim (PCIe+kern):", formatFloat(e2eMs, ffDecimal, 2), " ms | ", formatFloat(e2eEps, ffDecimal, 0), " aval/s | speedup=", formatFloat(e2eEps / cpuEps, ffDecimal, 2), "x | checksum=", formatFloat(gpuSink, ffDecimal, 4)

main()
