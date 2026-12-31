## Treino GPU (OpenCL em Nim puro) da julgadora ternaria de TFT na AMD RX 6600.
## Mesma matematica, split e formato de pesos (julgadora-ternaria-tft-v1) de treino/treinar.nim.

import std/[algorithm, json, math, os, sets, strformat, strutils, tables, times]
import ../src/gpu/opencl_wrapper
import extrator

const
  BatchLobbies = 32
  BatchBoards = BatchLobbies * 8
  KernelPath = "kernels/tft_ternary_train.cl"

type Rng = object
  estado: uint64

proc proximo(r: var Rng): uint64 =
  r.estado = r.estado + 0x9e3779b97f4a7c15'u64
  var z = r.estado
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc uniforme(r: var Rng): float64 =
  (r.proximo() shr 11).float64 / (1'u64 shl 53).float64

proc normal(r: var Rng): float64 =
  let u1 = max(r.uniforme(), 1e-12)
  let u2 = r.uniforme()
  sqrt(-2.0 * ln(u1)) * cos(2.0 * PI * u2)

proc embaralhar[T](r: var Rng, s: var seq[T]) =
  for i in countdown(s.len - 1, 1):
    let j = int(r.uniforme() * (i + 1).float64)
    swap(s[i], s[j])

type
  Codificado = object
    placement: int
    nivel: int
    idx: seq[int]
    val: seq[float32]
    baseline: float64

  Lobby = array[8, Codificado]

  Metricas = object
    paresAcerto: float64
    paresMesmoNivel: float64
    nParesMesmoNivel: int
    aucTop4: float64
    maeColocacao: float64

  GpuCtx = object
    context: cl_context
    queue: cl_command_queue
    device: cl_device_id
    program: cl_program
    devName: string
    kQuantW1: cl_kernel
    kQuantW2: cl_kernel
    kFwdHidden: cl_kernel
    kFwdOutLoss: cl_kernel
    kCompDPre: cl_kernel
    kBackW2: cl_kernel
    kBackB2: cl_kernel
    kBackB1: cl_kernel
    kBackW1: cl_kernel

proc initGpu(kernelPath: string): GpuCtx =
  if not initOpenCL():
    quit("OpenCL.dll nao encontrada.")
  var platform: cl_platform_id
  var numPlatforms: cl_uint
  if clGetPlatformIDs(1, addr platform, addr numPlatforms) != CL_SUCCESS or numPlatforms == 0:
    quit("Nenhuma plataforma OpenCL encontrada.")
  var numDevices: cl_uint
  if clGetDeviceIDs(platform, CL_DEVICE_TYPE_GPU, 1, addr result.device, addr numDevices) != CL_SUCCESS or numDevices == 0:
    quit("Nenhuma GPU OpenCL encontrada.")
  var nameBuf = newSeq[char](256)
  var nameLen: csize_t = 0
  discard clGetDeviceInfo(result.device, CL_DEVICE_NAME, 256, addr nameBuf[0], addr nameLen)
  result.devName = $cast[cstring](addr nameBuf[0])

  var err: cl_int
  result.context = clCreateContext(nil, 1, addr result.device, nil, nil, addr err)
  if err != CL_SUCCESS: quit("Erro clCreateContext: " & $err)
  result.queue = clCreateCommandQueue(result.context, result.device, 0, addr err)
  if err != CL_SUCCESS: quit("Erro clCreateCommandQueue: " & $err)

  let src = readFile(kernelPath)
  var cSrc = src.cstring
  var srcLen = csize_t(src.len)
  result.program = clCreateProgramWithSource(result.context, 1, cast[cstringArray](addr cSrc), addr srcLen, addr err)
  if err != CL_SUCCESS: quit("Erro clCreateProgramWithSource: " & $err)
  err = clBuildProgram(result.program, 1, addr result.device, "-cl-fast-relaxed-math", nil, nil)
  if err != CL_SUCCESS:
    var logBuf = newSeq[char](16384)
    var logLen: csize_t = 0
    discard clGetProgramBuildInfo(result.program, result.device, CL_PROGRAM_BUILD_LOG, 16384, addr logBuf[0], addr logLen)
    quit("Erro clBuildProgram:\n" & $cast[cstring](addr logBuf[0]))

  template mk(name: string): cl_kernel =
    let kk = clCreateKernel(result.program, name.cstring, addr err)
    if err != CL_SUCCESS: quit("Erro clCreateKernel(" & name & "): " & $err)
    kk

  result.kQuantW1 = mk("quantize_w1")
  result.kQuantW2 = mk("quantize_w2")
  result.kFwdHidden = mk("forward_hidden")
  result.kFwdOutLoss = mk("forward_out_and_loss")
  result.kCompDPre = mk("compute_dpre")
  result.kBackW2 = mk("backward_adam_w2")
  result.kBackB2 = mk("backward_adam_b2")
  result.kBackB1 = mk("backward_adam_b1")
  result.kBackW1 = mk("backward_adam_w1")

proc closeGpu(g: var GpuCtx) =
  discard clReleaseKernel(g.kQuantW1)
  discard clReleaseKernel(g.kQuantW2)
  discard clReleaseKernel(g.kFwdHidden)
  discard clReleaseKernel(g.kFwdOutLoss)
  discard clReleaseKernel(g.kCompDPre)
  discard clReleaseKernel(g.kBackW2)
  discard clReleaseKernel(g.kBackB2)
  discard clReleaseKernel(g.kBackB1)
  discard clReleaseKernel(g.kBackW1)
  discard clReleaseProgram(g.program)
  discard clReleaseCommandQueue(g.queue)
  discard clReleaseContext(g.context)

proc codificar(tabuleiros: seq[Tabuleiro],
               vocab: Table[string, int]): Table[string, Lobby] =
  var porPartida = initTable[string, seq[Codificado]]()
  for t in tabuleiros:
    var c = Codificado(placement: t.placement, nivel: t.nivel,
      baseline: t.somaEstrelas.float64 + 0.5 * t.totalItens.float64 + t.nivel.float64)
    for i, nome in t.nomes:
      if vocab.hasKey(nome):
        c.idx.add vocab[nome]
        c.val.add t.valores[i]
    porPartida.mgetOrPut(t.matchId, @[]).add c
  for id, boards in porPartida:
    if boards.len == 8:
      var lobby: Lobby
      for i in 0..7: lobby[i] = boards[i]
      result[id] = lobby

proc quantizarLinhaCpu(w: openArray[float32], inicio, n: int,
                       destino: var seq[float32], escala: var float32) =
  var soma = 0.0'f64
  for i in 0..<n: soma += abs(w[inicio + i].float64)
  escala = (soma / n.float64).float32
  if escala == 0: escala = 1e-6'f32
  for i in 0..<n:
    let q = clamp(round(w[inicio + i] / escala), -1.0'f32, 1.0'f32)
    destino[inicio + i] = q * escala

proc avaliar(forcas: seq[array[8, float64]], lobbies: seq[Lobby]): Metricas =
  var acertos, pares = 0.0
  var acertosNivel, paresNivel = 0.0
  var erroColocacao = 0.0
  var nBoards = 0
  var positivos, negativos: seq[float64] = @[]
  for li, lobby in lobbies:
    var ordem = @[0, 1, 2, 3, 4, 5, 6, 7]
    ordem.sort(proc(a, b: int): int = cmp(forcas[li][b], forcas[li][a]))
    var prevista: array[8, int]
    for pos, b in ordem: prevista[b] = pos + 1
    for b in 0..7:
      erroColocacao += abs(prevista[b] - lobby[b].placement).float64
      inc nBoards
      if lobby[b].placement <= 4: positivos.add forcas[li][b]
      else: negativos.add forcas[li][b]
    for a in 0..7:
      for b in 0..7:
        if lobby[a].placement < lobby[b].placement:
          pares += 1.0
          let acertou = if forcas[li][a] > forcas[li][b]: 1.0
                        elif forcas[li][a] == forcas[li][b]: 0.5
                        else: 0.0
          acertos += acertou
          if lobby[a].nivel == lobby[b].nivel:
            paresNivel += 1.0
            acertosNivel += acertou
  result.paresAcerto = acertos / pares
  result.paresMesmoNivel = if paresNivel > 0: acertosNivel / paresNivel else: 0.0
  result.nParesMesmoNivel = int(paresNivel)
  result.maeColocacao = erroColocacao / nBoards.float64
  var vitorias = 0.0
  for p in positivos:
    for n in negativos:
      if p > n: vitorias += 1.0
      elif p == n: vitorias += 0.5
  result.aucTop4 = vitorias / (positivos.len * negativos.len).float64

proc forcasRedeCpu(d, h: int, w1, b1, w2: seq[float32], b2: array[2, float32],
                   lobbies: seq[Lobby], cabeca: int): seq[array[8, float64]] =
  var w1Ef = newSeq[float32](h * d)
  var w2Ef = newSeq[float32](2 * h)
  var esc1 = newSeq[float32](h)
  var esc2: array[2, float32]
  for linha in 0..<h:
    quantizarLinhaCpu(w1, linha * d, d, w1Ef, esc1[linha])
  for s in 0..1:
    quantizarLinhaCpu(w2, s * h, h, w2Ef, esc2[s])
  var oculto = newSeq[float32](h)
  result = newSeq[array[8, float64]](lobbies.len)
  for li, lobby in lobbies:
    for b in 0..7:
      for linha in 0..<h:
        var soma = b1[linha]
        let base = linha * d
        for k in 0..<lobby[b].idx.len:
          soma += w1Ef[base + lobby[b].idx[k]] * lobby[b].val[k]
        oculto[linha] = tanh(soma.float64).float32
      var soma2 = b2[cabeca]
      let base2 = cabeca * h
      for linha in 0..<h:
        soma2 += w2Ef[base2 + linha] * oculto[linha]
      result[li][b] = soma2.float64

proc forcasBaseline(lobbies: seq[Lobby]): seq[array[8, float64]] =
  for lobby in lobbies:
    var f: array[8, float64]
    for b in 0..7: f[b] = lobby[b].baseline
    result.add f

proc salvarPesos(d, h: int, w1, b1, w2: seq[float32], b2: array[2, float32],
                 vocab: Table[string, int], caminho: string) =
  var w1Ef = newSeq[float32](h * d)
  var w2Ef = newSeq[float32](2 * h)
  var esc1 = newSeq[float32](h)
  var esc2: array[2, float32]
  for linha in 0..<h:
    quantizarLinhaCpu(w1, linha * d, d, w1Ef, esc1[linha])
  for s in 0..1:
    quantizarLinhaCpu(w2, s * h, h, w2Ef, esc2[s])
  var nomes = newSeq[string](vocab.len)
  for nome, idx in vocab: nomes[idx] = nome
  let cabecalho = %*{
    "formato": "julgadora-ternaria-tft-v1",
    "entrada": d, "oculto": h,
    "escala1": esc1, "escala2": esc2,
    "b1": b1, "b2": b2,
    "vocabulario": nomes
  }
  let totalTrits = h * d + 2 * h
  var packed = newString((totalTrits + 4) div 5)
  for grupo in 0..<packed.len:
    var b = 0
    var pot = 1
    for k in 0..4:
      let idx = grupo * 5 + k
      var trit = 1
      if idx < totalTrits:
        let v = if idx < h * d: w1Ef[idx] else: w2Ef[idx - h * d]
        trit = if v > 0: 2 elif v < 0: 0 else: 1
      b += trit * pot
      pot *= 3
    packed[grupo] = char(b)
  writeFile(caminho, $cabecalho & "\n" & packed)

proc treinarGpu(g: var GpuCtx, d, h: int, lobbies, validacao: seq[Lobby],
                epocas: int, seedShuffle: uint64,
                w1, b1, w2: var seq[float32], b2: var array[2, float32]):
                tuple[perda: float64, melhorEpoca: int, validacaoPares: float64] =
  var err: cl_int
  let w1Bytes = csize_t(w1.len * 4)
  let b1Bytes = csize_t(h * 4)
  let w2Bytes = csize_t(w2.len * 4)
  let b2Bytes = csize_t(2 * 4)
  var zerosW1 = newSeq[float32](w1.len)
  var zerosB1 = newSeq[float32](h)
  var zerosW2 = newSeq[float32](w2.len)
  var zerosB2 = [0.0'f32, 0.0'f32]

  let bufW1 = clCreateBuffer(g.context, CL_MEM_READ_WRITE or CL_MEM_COPY_HOST_PTR, w1Bytes, addr w1[0], addr err)
  let bufM1 = clCreateBuffer(g.context, CL_MEM_READ_WRITE or CL_MEM_COPY_HOST_PTR, w1Bytes, addr zerosW1[0], addr err)
  let bufV1 = clCreateBuffer(g.context, CL_MEM_READ_WRITE or CL_MEM_COPY_HOST_PTR, w1Bytes, addr zerosW1[0], addr err)
  let bufW1Ef = clCreateBuffer(g.context, CL_MEM_READ_WRITE, w1Bytes, nil, addr err)
  let bufEsc1 = clCreateBuffer(g.context, CL_MEM_READ_WRITE, b1Bytes, nil, addr err)

  let bufB1 = clCreateBuffer(g.context, CL_MEM_READ_WRITE or CL_MEM_COPY_HOST_PTR, b1Bytes, addr b1[0], addr err)
  let bufMB1 = clCreateBuffer(g.context, CL_MEM_READ_WRITE or CL_MEM_COPY_HOST_PTR, b1Bytes, addr zerosB1[0], addr err)
  let bufVB1 = clCreateBuffer(g.context, CL_MEM_READ_WRITE or CL_MEM_COPY_HOST_PTR, b1Bytes, addr zerosB1[0], addr err)

  let bufW2 = clCreateBuffer(g.context, CL_MEM_READ_WRITE or CL_MEM_COPY_HOST_PTR, w2Bytes, addr w2[0], addr err)
  let bufM2 = clCreateBuffer(g.context, CL_MEM_READ_WRITE or CL_MEM_COPY_HOST_PTR, w2Bytes, addr zerosW2[0], addr err)
  let bufV2 = clCreateBuffer(g.context, CL_MEM_READ_WRITE or CL_MEM_COPY_HOST_PTR, w2Bytes, addr zerosW2[0], addr err)
  let bufW2Ef = clCreateBuffer(g.context, CL_MEM_READ_WRITE, w2Bytes, nil, addr err)
  let bufEsc2 = clCreateBuffer(g.context, CL_MEM_READ_WRITE, b2Bytes, nil, addr err)

  let bufB2 = clCreateBuffer(g.context, CL_MEM_READ_WRITE or CL_MEM_COPY_HOST_PTR, b2Bytes, addr b2[0], addr err)
  let bufMB2 = clCreateBuffer(g.context, CL_MEM_READ_WRITE or CL_MEM_COPY_HOST_PTR, b2Bytes, addr zerosB2[0], addr err)
  let bufVB2 = clCreateBuffer(g.context, CL_MEM_READ_WRITE or CL_MEM_COPY_HOST_PTR, b2Bytes, addr zerosB2[0], addr err)

  let bufOculto = clCreateBuffer(g.context, CL_MEM_READ_WRITE, csize_t(BatchBoards * h * 4), nil, addr err)
  let bufDSaida = clCreateBuffer(g.context, CL_MEM_READ_WRITE, csize_t(BatchBoards * 2 * 4), nil, addr err)
  let bufDPre = clCreateBuffer(g.context, CL_MEM_READ_WRITE, csize_t(BatchBoards * h * 4), nil, addr err)
  let bufPl = clCreateBuffer(g.context, CL_MEM_READ_ONLY, csize_t(BatchBoards * 4), nil, addr err)
  let bufLoss = clCreateBuffer(g.context, CL_MEM_WRITE_ONLY, csize_t(BatchLobbies * 4), nil, addr err)
  let bufPairs = clCreateBuffer(g.context, CL_MEM_WRITE_ONLY, csize_t(BatchLobbies * 4), nil, addr err)

  let bufFeatOff = clCreateBuffer(g.context, CL_MEM_READ_ONLY, csize_t(BatchBoards * 4), nil, addr err)
  let bufFeatCnt = clCreateBuffer(g.context, CL_MEM_READ_ONLY, csize_t(BatchBoards * 4), nil, addr err)
  let maxFeats = BatchBoards * 128
  let bufFeatIdx = clCreateBuffer(g.context, CL_MEM_READ_ONLY, csize_t(maxFeats * 4), nil, addr err)
  let bufFeatVal = clCreateBuffer(g.context, CL_MEM_READ_ONLY, csize_t(maxFeats * 4), nil, addr err)

  let bufColOff = clCreateBuffer(g.context, CL_MEM_READ_ONLY, csize_t(d * 4), nil, addr err)
  let bufColCnt = clCreateBuffer(g.context, CL_MEM_READ_ONLY, csize_t(d * 4), nil, addr err)
  let bufColBoards = clCreateBuffer(g.context, CL_MEM_READ_ONLY, csize_t(maxFeats * 4), nil, addr err)
  let bufColVals = clCreateBuffer(g.context, CL_MEM_READ_ONLY, csize_t(maxFeats * 4), nil, addr err)

  defer:
    for buf in [bufW1, bufM1, bufV1, bufW1Ef, bufEsc1, bufB1, bufMB1, bufVB1,
                bufW2, bufM2, bufV2, bufW2Ef, bufEsc2, bufB2, bufMB2, bufVB2,
                bufOculto, bufDSaida, bufDPre, bufPl, bufLoss, bufPairs,
                bufFeatOff, bufFeatCnt, bufFeatIdx, bufFeatVal,
                bufColOff, bufColCnt, bufColBoards, bufColVals]:
      discard clReleaseMemObject(buf)

  var dArg = int32(d)
  var hArg = int32(h)
  var lrArg = 0.01'f32
  var wdArg = 1e-4'f32

  # Static kernel args
  discard clSetKernelArg(g.kQuantW1, 0, csize_t(sizeof(cl_mem)), unsafeAddr bufW1)
  discard clSetKernelArg(g.kQuantW1, 1, csize_t(sizeof(cl_mem)), unsafeAddr bufW1Ef)
  discard clSetKernelArg(g.kQuantW1, 2, csize_t(sizeof(cl_mem)), unsafeAddr bufEsc1)
  discard clSetKernelArg(g.kQuantW1, 3, csize_t(4), addr dArg)
  discard clSetKernelArg(g.kQuantW1, 4, csize_t(4), addr hArg)

  discard clSetKernelArg(g.kQuantW2, 0, csize_t(sizeof(cl_mem)), unsafeAddr bufW2)
  discard clSetKernelArg(g.kQuantW2, 1, csize_t(sizeof(cl_mem)), unsafeAddr bufW2Ef)
  discard clSetKernelArg(g.kQuantW2, 2, csize_t(sizeof(cl_mem)), unsafeAddr bufEsc2)
  discard clSetKernelArg(g.kQuantW2, 3, csize_t(4), addr hArg)

  discard clSetKernelArg(g.kFwdHidden, 0, csize_t(sizeof(cl_mem)), unsafeAddr bufW1Ef)
  discard clSetKernelArg(g.kFwdHidden, 1, csize_t(sizeof(cl_mem)), unsafeAddr bufB1)
  discard clSetKernelArg(g.kFwdHidden, 2, csize_t(sizeof(cl_mem)), unsafeAddr bufFeatOff)
  discard clSetKernelArg(g.kFwdHidden, 3, csize_t(sizeof(cl_mem)), unsafeAddr bufFeatCnt)
  discard clSetKernelArg(g.kFwdHidden, 4, csize_t(sizeof(cl_mem)), unsafeAddr bufFeatIdx)
  discard clSetKernelArg(g.kFwdHidden, 5, csize_t(sizeof(cl_mem)), unsafeAddr bufFeatVal)
  discard clSetKernelArg(g.kFwdHidden, 6, csize_t(sizeof(cl_mem)), unsafeAddr bufOculto)
  discard clSetKernelArg(g.kFwdHidden, 7, csize_t(4), addr dArg)
  discard clSetKernelArg(g.kFwdHidden, 8, csize_t(4), addr hArg)

  discard clSetKernelArg(g.kFwdOutLoss, 0, csize_t(sizeof(cl_mem)), unsafeAddr bufW2Ef)
  discard clSetKernelArg(g.kFwdOutLoss, 1, csize_t(sizeof(cl_mem)), unsafeAddr bufB2)
  discard clSetKernelArg(g.kFwdOutLoss, 2, csize_t(sizeof(cl_mem)), unsafeAddr bufOculto)
  discard clSetKernelArg(g.kFwdOutLoss, 3, csize_t(sizeof(cl_mem)), unsafeAddr bufPl)
  discard clSetKernelArg(g.kFwdOutLoss, 4, csize_t(sizeof(cl_mem)), unsafeAddr bufDSaida)
  discard clSetKernelArg(g.kFwdOutLoss, 5, csize_t(sizeof(cl_mem)), unsafeAddr bufLoss)
  discard clSetKernelArg(g.kFwdOutLoss, 6, csize_t(sizeof(cl_mem)), unsafeAddr bufPairs)
  discard clSetKernelArg(g.kFwdOutLoss, 7, csize_t(4), addr hArg)

  discard clSetKernelArg(g.kCompDPre, 0, csize_t(sizeof(cl_mem)), unsafeAddr bufW2Ef)
  discard clSetKernelArg(g.kCompDPre, 1, csize_t(sizeof(cl_mem)), unsafeAddr bufOculto)
  discard clSetKernelArg(g.kCompDPre, 2, csize_t(sizeof(cl_mem)), unsafeAddr bufDSaida)
  discard clSetKernelArg(g.kCompDPre, 3, csize_t(sizeof(cl_mem)), unsafeAddr bufDPre)
  discard clSetKernelArg(g.kCompDPre, 4, csize_t(4), addr hArg)

  discard clSetKernelArg(g.kBackW2, 0, csize_t(sizeof(cl_mem)), unsafeAddr bufW2)
  discard clSetKernelArg(g.kBackW2, 1, csize_t(sizeof(cl_mem)), unsafeAddr bufM2)
  discard clSetKernelArg(g.kBackW2, 2, csize_t(sizeof(cl_mem)), unsafeAddr bufV2)
  discard clSetKernelArg(g.kBackW2, 3, csize_t(sizeof(cl_mem)), unsafeAddr bufOculto)
  discard clSetKernelArg(g.kBackW2, 4, csize_t(sizeof(cl_mem)), unsafeAddr bufDSaida)
  discard clSetKernelArg(g.kBackW2, 5, csize_t(4), addr hArg)
  discard clSetKernelArg(g.kBackW2, 8, csize_t(4), addr lrArg)
  discard clSetKernelArg(g.kBackW2, 9, csize_t(4), addr wdArg)

  discard clSetKernelArg(g.kBackB2, 0, csize_t(sizeof(cl_mem)), unsafeAddr bufB2)
  discard clSetKernelArg(g.kBackB2, 1, csize_t(sizeof(cl_mem)), unsafeAddr bufMB2)
  discard clSetKernelArg(g.kBackB2, 2, csize_t(sizeof(cl_mem)), unsafeAddr bufVB2)
  discard clSetKernelArg(g.kBackB2, 3, csize_t(sizeof(cl_mem)), unsafeAddr bufDSaida)
  discard clSetKernelArg(g.kBackB2, 6, csize_t(4), addr lrArg)

  discard clSetKernelArg(g.kBackB1, 0, csize_t(sizeof(cl_mem)), unsafeAddr bufB1)
  discard clSetKernelArg(g.kBackB1, 1, csize_t(sizeof(cl_mem)), unsafeAddr bufMB1)
  discard clSetKernelArg(g.kBackB1, 2, csize_t(sizeof(cl_mem)), unsafeAddr bufVB1)
  discard clSetKernelArg(g.kBackB1, 3, csize_t(sizeof(cl_mem)), unsafeAddr bufDPre)
  discard clSetKernelArg(g.kBackB1, 4, csize_t(4), addr hArg)
  discard clSetKernelArg(g.kBackB1, 7, csize_t(4), addr lrArg)

  discard clSetKernelArg(g.kBackW1, 0, csize_t(sizeof(cl_mem)), unsafeAddr bufW1)
  discard clSetKernelArg(g.kBackW1, 1, csize_t(sizeof(cl_mem)), unsafeAddr bufM1)
  discard clSetKernelArg(g.kBackW1, 2, csize_t(sizeof(cl_mem)), unsafeAddr bufV1)
  discard clSetKernelArg(g.kBackW1, 3, csize_t(sizeof(cl_mem)), unsafeAddr bufDPre)
  discard clSetKernelArg(g.kBackW1, 4, csize_t(sizeof(cl_mem)), unsafeAddr bufColOff)
  discard clSetKernelArg(g.kBackW1, 5, csize_t(sizeof(cl_mem)), unsafeAddr bufColCnt)
  discard clSetKernelArg(g.kBackW1, 6, csize_t(sizeof(cl_mem)), unsafeAddr bufColBoards)
  discard clSetKernelArg(g.kBackW1, 7, csize_t(sizeof(cl_mem)), unsafeAddr bufColVals)
  discard clSetKernelArg(g.kBackW1, 8, csize_t(4), addr dArg)
  discard clSetKernelArg(g.kBackW1, 9, csize_t(4), addr hArg)
  discard clSetKernelArg(g.kBackW1, 11, csize_t(4), addr lrArg)
  discard clSetKernelArg(g.kBackW1, 12, csize_t(4), addr wdArg)

  var rng = Rng(estado: seedShuffle)
  var ordem = newSeq[int](lobbies.len)
  for i in 0..<ordem.len: ordem[i] = i

  var featOff = newSeq[int32](BatchBoards)
  var featCnt = newSeq[int32](BatchBoards)
  var featIdx = newSeqOfCap[int32](BatchBoards * 40)
  var featVal = newSeqOfCap[float32](BatchBoards * 40)
  var pls = newSeq[int32](BatchBoards)
  var colBuckets = newSeq[seq[tuple[b: int32, v: float32]]](d)
  var colOff = newSeq[int32](d)
  var colCnt = newSeq[int32](d)
  var colBoards = newSeqOfCap[int32](BatchBoards * 40)
  var colVals = newSeqOfCap[float32](BatchBoards * 40)
  var lossHost = newSeq[float32](BatchLobbies)
  var pairsHost = newSeq[int32](BatchLobbies)

  var melhorVal = -1.0
  var semMelhora = 0
  var copiaW1, copiaB1, copiaW2: seq[float32]
  var copiaB2: array[2, float32]
  var passo = 0

  for epoca in 1..epocas:
    rng.embaralhar(ordem)
    var perdaTotal = 0.0
    var paresTotal = 0
    var inicio = 0
    while inicio < ordem.len:
      let fim = min(inicio + BatchLobbies, ordem.len)
      let nLob = fim - inicio
      let nBrd = nLob * 8

      featIdx.setLen(0)
      featVal.setLen(0)
      for col in 0..<d: colBuckets[col].setLen(0)

      var bIdx = 0
      for oi in inicio..<fim:
        let lobby = lobbies[ordem[oi]]
        for b in 0..7:
          pls[bIdx] = int32(lobby[b].placement)
          featOff[bIdx] = int32(featIdx.len)
          let cLen = lobby[b].idx.len
          featCnt[bIdx] = int32(cLen)
          for k in 0..<cLen:
            let col = lobby[b].idx[k]
            let val = lobby[b].val[k]
            featIdx.add(int32(col))
            featVal.add(val)
            colBuckets[col].add((int32(bIdx), val))
          inc bIdx

      colBoards.setLen(0)
      colVals.setLen(0)
      for col in 0..<d:
        colOff[col] = int32(colBoards.len)
        colCnt[col] = int32(colBuckets[col].len)
        for item in colBuckets[col]:
          colBoards.add(item.b)
          colVals.add(item.v)

      # Upload batch
      discard clEnqueueWriteBuffer(g.queue, bufPl, 0, 0, csize_t(nBrd * 4), addr pls[0], 0, nil, nil)
      discard clEnqueueWriteBuffer(g.queue, bufFeatOff, 0, 0, csize_t(nBrd * 4), addr featOff[0], 0, nil, nil)
      discard clEnqueueWriteBuffer(g.queue, bufFeatCnt, 0, 0, csize_t(nBrd * 4), addr featCnt[0], 0, nil, nil)
      if featIdx.len > 0:
        discard clEnqueueWriteBuffer(g.queue, bufFeatIdx, 0, 0, csize_t(featIdx.len * 4), addr featIdx[0], 0, nil, nil)
        discard clEnqueueWriteBuffer(g.queue, bufFeatVal, 0, 0, csize_t(featVal.len * 4), addr featVal[0], 0, nil, nil)
      discard clEnqueueWriteBuffer(g.queue, bufColOff, 0, 0, csize_t(d * 4), addr colOff[0], 0, nil, nil)
      discard clEnqueueWriteBuffer(g.queue, bufColCnt, 0, 0, csize_t(d * 4), addr colCnt[0], 0, nil, nil)
      if colBoards.len > 0:
        discard clEnqueueWriteBuffer(g.queue, bufColBoards, 0, 0, csize_t(colBoards.len * 4), addr colBoards[0], 0, nil, nil)
        discard clEnqueueWriteBuffer(g.queue, bufColVals, 0, 0, csize_t(colVals.len * 4), addr colVals[0], 0, nil, nil)

      inc passo
      let t = passo.float64
      var bc1Arg = (1.0 - pow(0.9, t)).float32
      var bc2Arg = (1.0 - pow(0.999, t)).float32
      var invLoteArg = (1.0 / nLob.float64).float32
      var nBrdArg = int32(nBrd)
      var nLobArg = int32(nLob)

      # 1. Quantiza pesos
      var gH = csize_t(h)
      var g2 = csize_t(2)
      discard clEnqueueNDRangeKernel(g.queue, g.kQuantW1, 1, nil, addr gH, nil, 0, nil, nil)
      discard clEnqueueNDRangeKernel(g.queue, g.kQuantW2, 1, nil, addr g2, nil, 0, nil, nil)

      # 2. Forward hidden
      discard clSetKernelArg(g.kFwdHidden, 9, csize_t(4), addr nBrdArg)
      var gFwd = csize_t(nBrd * h)
      discard clEnqueueNDRangeKernel(g.queue, g.kFwdHidden, 1, nil, addr gFwd, nil, 0, nil, nil)

      # 3. Forward out + loss + dSaida
      discard clSetKernelArg(g.kFwdOutLoss, 8, csize_t(4), addr nLobArg)
      var gLob = csize_t(nLob)
      discard clEnqueueNDRangeKernel(g.queue, g.kFwdOutLoss, 1, nil, addr gLob, nil, 0, nil, nil)

      # 4. dPre (antes de atualizar w2!)
      discard clSetKernelArg(g.kCompDPre, 5, csize_t(4), addr nBrdArg)
      discard clEnqueueNDRangeKernel(g.queue, g.kCompDPre, 1, nil, addr gFwd, nil, 0, nil, nil)

      # 5. Adam W2, B2, B1, W1
      discard clSetKernelArg(g.kBackW2, 6, csize_t(4), addr nBrdArg)
      discard clSetKernelArg(g.kBackW2, 7, csize_t(4), addr invLoteArg)
      discard clSetKernelArg(g.kBackW2, 10, csize_t(4), addr bc1Arg)
      discard clSetKernelArg(g.kBackW2, 11, csize_t(4), addr bc2Arg)
      var gW2 = csize_t(2 * h)
      discard clEnqueueNDRangeKernel(g.queue, g.kBackW2, 1, nil, addr gW2, nil, 0, nil, nil)

      discard clSetKernelArg(g.kBackB2, 4, csize_t(4), addr nBrdArg)
      discard clSetKernelArg(g.kBackB2, 5, csize_t(4), addr invLoteArg)
      discard clSetKernelArg(g.kBackB2, 7, csize_t(4), addr bc1Arg)
      discard clSetKernelArg(g.kBackB2, 8, csize_t(4), addr bc2Arg)
      discard clEnqueueNDRangeKernel(g.queue, g.kBackB2, 1, nil, addr g2, nil, 0, nil, nil)

      discard clSetKernelArg(g.kBackB1, 5, csize_t(4), addr nBrdArg)
      discard clSetKernelArg(g.kBackB1, 6, csize_t(4), addr invLoteArg)
      discard clSetKernelArg(g.kBackB1, 8, csize_t(4), addr bc1Arg)
      discard clSetKernelArg(g.kBackB1, 9, csize_t(4), addr bc2Arg)
      discard clEnqueueNDRangeKernel(g.queue, g.kBackB1, 1, nil, addr gH, nil, 0, nil, nil)

      discard clSetKernelArg(g.kBackW1, 10, csize_t(4), addr invLoteArg)
      discard clSetKernelArg(g.kBackW1, 13, csize_t(4), addr bc1Arg)
      discard clSetKernelArg(g.kBackW1, 14, csize_t(4), addr bc2Arg)
      var gW1 = csize_t(h * d)
      discard clEnqueueNDRangeKernel(g.queue, g.kBackW1, 1, nil, addr gW1, nil, 0, nil, nil)

      # Ler perda do mini-lote
      discard clEnqueueReadBuffer(g.queue, bufLoss, 0, 0, csize_t(nLob * 4), addr lossHost[0], 0, nil, nil)
      discard clEnqueueReadBuffer(g.queue, bufPairs, 1, 0, csize_t(nLob * 4), addr pairsHost[0], 0, nil, nil)
      for i in 0..<nLob:
        perdaTotal += lossHost[i].float64
        paresTotal += pairsHost[i].int

      inicio = fim

    result.perda = perdaTotal / max(paresTotal, 1).float64

    # Baixa pesos ao fim da epoca para validar (early stopping)
    discard clEnqueueReadBuffer(g.queue, bufW1, 0, 0, w1Bytes, addr w1[0], 0, nil, nil)
    discard clEnqueueReadBuffer(g.queue, bufB1, 0, 0, b1Bytes, addr b1[0], 0, nil, nil)
    discard clEnqueueReadBuffer(g.queue, bufW2, 0, 0, w2Bytes, addr w2[0], 0, nil, nil)
    discard clEnqueueReadBuffer(g.queue, bufB2, 1, 0, b2Bytes, addr b2[0], 0, nil, nil)

    if validacao.len > 0:
      let val = avaliar(forcasRedeCpu(d, h, w1, b1, w2, b2, validacao, 0), validacao)
      if val.paresAcerto > melhorVal:
        melhorVal = val.paresAcerto
        result.melhorEpoca = epoca
        result.validacaoPares = val.paresAcerto
        copiaW1 = w1
        copiaB1 = b1
        copiaW2 = w2
        copiaB2 = b2
        semMelhora = 0
      else:
        inc semMelhora
        if semMelhora >= 6:
          break

  if copiaW1.len > 0:
    w1 = copiaW1
    b1 = copiaB1
    w2 = copiaW2
    b2 = copiaB2

proc main() =
  var dirDataset = "../dataset/partidas"
  var dirSaida = "."
  var epocas = 25
  var baseSeed: uint64 = 1234'u64
  var ensembleK = 1
  var tamanhos = @[512, 1024, 2048]
  var i = 1
  while i <= paramCount():
    case paramStr(i)
    of "--dataset": inc i; dirDataset = paramStr(i)
    of "--saida": inc i; dirSaida = paramStr(i)
    of "--epocas": inc i; epocas = parseInt(paramStr(i))
    of "--semente": inc i; baseSeed = parseBiggestUInt(paramStr(i))
    of "--ensemble": inc i; ensembleK = max(1, parseInt(paramStr(i)))
    of "--oculto":
      inc i
      tamanhos = if paramStr(i) == "todos": @[512, 1024, 2048, 4096, 8192]
                 else: @[parseInt(paramStr(i))]
    else:
      quit("Uso: treinar_gpu --dataset DIR --saida DIR --epocas N --oculto 512|1024|2048|4096|8192|todos [--semente S] [--ensemble K]")
    inc i

  var gpu = initGpu(KernelPath)
  defer: gpu.closeGpu()
  echo &"GPU OpenCL: {gpu.devName}"

  let (tabuleiros, partidas, puladas) = extrair(dirDataset)
  echo &"Dataset: {partidas} partidas ranked, {tabuleiros.len} tabuleiros (puladas: {puladas})"
  if partidas < 20:
    quit("Dataset pequeno demais.")

  var ids: seq[string] = @[]
  var vistos = initHashSet[string]()
  for t in tabuleiros:
    if t.matchId notin vistos:
      vistos.incl t.matchId
      ids.add t.matchId
  ids.sort()
  var rngSplit = Rng(estado: 42)
  rngSplit.embaralhar(ids)
  let nTeste = max(1, ids.len div 5)
  let idsTeste = ids[0..<nTeste].toHashSet()
  var treinoBruto, testeBruto: seq[Tabuleiro] = @[]
  for t in tabuleiros:
    if t.matchId in idsTeste: testeBruto.add t
    else: treinoBruto.add t

  var nomesSet = initHashSet[string]()
  for t in treinoBruto:
    for nome in t.nomes: nomesSet.incl nome
  var nomes = newSeq[string](nomesSet.len)
  var pos = 0
  for nome in nomesSet:
    nomes[pos] = nome
    inc pos
  nomes.sort()
  var vocab = initTable[string, int]()
  for idx, nome in nomes: vocab[nome] = idx
  let d = nomes.len

  let treinoMapa = codificar(treinoBruto, vocab)
  let testeMapa = codificar(testeBruto, vocab)
  var lobbiesTreino, lobbiesTeste: seq[Lobby] = @[]
  for _, lobby in treinoMapa: lobbiesTreino.add lobby
  for _, lobby in testeMapa: lobbiesTeste.add lobby

  var rngVal = Rng(estado: 999)
  var idxTreino = newSeq[int](lobbiesTreino.len)
  for k in 0..<idxTreino.len: idxTreino[k] = k
  rngVal.embaralhar(idxTreino)
  let nVal = max(1, lobbiesTreino.len * 15 div 100)
  var lobbiesVal, lobbiesTreinoReal: seq[Lobby] = @[]
  for p, idx in idxTreino:
    if p < nVal: lobbiesVal.add lobbiesTreino[idx]
    else: lobbiesTreinoReal.add lobbiesTreino[idx]

  echo &"Split: {lobbiesTreinoReal.len} treino, {lobbiesVal.len} validacao, {lobbiesTeste.len} teste ({lobbiesTeste.len * 28} pares)"
  echo &"Dimensao da entrada: {d} caracteristicas"
  let base = avaliar(forcasBaseline(lobbiesTeste), lobbiesTeste)
  echo &"Baseline simples: pares {base.paresAcerto * 100:.1f}%, mesmo nivel {base.paresMesmoNivel * 100:.1f}% ({base.nParesMesmoNivel} pares), AUC top4 {base.aucTop4:.3f}, MAE {base.maeColocacao:.2f}"

  createDir(dirSaida)
  for h in tamanhos:
    var sumForcas0 = newSeq[array[8, float64]](lobbiesTeste.len)
    var sumForcas1 = newSeq[array[8, float64]](lobbiesTeste.len)
    for k in 1..ensembleK:
      let seedInit = baseSeed + uint64(k - 1) * 1000'u64
      let seedShuf = 777'u64 + uint64(k - 1) * 1000'u64
      var rngT = Rng(estado: seedInit)
      var w1 = newSeq[float32](h * d)
      var b1 = newSeq[float32](h)
      var w2 = newSeq[float32](2 * h)
      var b2 = [0.0'f32, 0.0'f32]
      let d1 = 1.0 / sqrt(30.0)
      for idx in 0..<w1.len: w1[idx] = (rngT.normal() * d1).float32
      let d2 = 1.0 / sqrt(h.float64)
      for idx in 0..<w2.len: w2[idx] = (rngT.normal() * d2).float32

      let t0 = epochTime()
      let res = treinarGpu(gpu, d, h, lobbiesTreinoReal, lobbiesVal, epocas, seedShuf, w1, b1, w2, b2)
      let dt = epochTime() - t0

      let f0 = forcasRedeCpu(d, h, w1, b1, w2, b2, lobbiesTeste, 0)
      let f1 = forcasRedeCpu(d, h, w1, b1, w2, b2, lobbiesTeste, 1)
      for li in 0..<lobbiesTeste.len:
        for b in 0..7:
          sumForcas0[li][b] += f0[li][b]
          sumForcas1[li][b] += f1[li][b]

      let mT = avaliar(f0, lobbiesTeste)
      let aucT = avaliar(f1, lobbiesTeste).aucTop4
      let suffix = if ensembleK > 1: &"_s{k}" else: ""
      let outPath = dirSaida / &"pesos_ternario_{h}{suffix}.bin"
      salvarPesos(d, h, w1, b1, w2, b2, vocab, outPath)
      let kb = getFileSize(outPath).float64 / 1024.0
      echo &"GPU Oculto {h}{suffix} (seed={seedInit}, melhor epoca {res.melhorEpoca}/{epocas}, val {res.validacaoPares * 100:.1f}%, treino {dt:.1f}s):"
      echo &"  ternaria: pares {mT.paresAcerto * 100:.1f}%, mesmo nivel {mT.paresMesmoNivel * 100:.1f}%, AUC top4 {aucT:.3f}, MAE {mT.maeColocacao:.2f}, perda {res.perda:.3f}"
      echo &"  pesos: {int(round(kb))} KB -> {outPath}"

    if ensembleK > 1:
      for li in 0..<lobbiesTeste.len:
        for b in 0..7:
          sumForcas0[li][b] /= ensembleK.float64
          sumForcas1[li][b] /= ensembleK.float64
      let mEns = avaliar(sumForcas0, lobbiesTeste)
      let aucEns = avaliar(sumForcas1, lobbiesTeste).aucTop4
      echo &"=== ENSEMBLE {ensembleK}x Oculto {h} (media das notas) ==="
      echo &"  ensemble: pares {mEns.paresAcerto * 100:.2f}%, mesmo nivel {mEns.paresMesmoNivel * 100:.2f}% ({mEns.nParesMesmoNivel} pares), AUC top4 {aucEns:.4f}, MAE {mEns.maeColocacao:.3f}"

when isMainModule:
  main()
