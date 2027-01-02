## Julgadora ternária de TFT: nasce ternária, sem professor.
##
## O rótulo é a colocação real. O treino compara os pares do mesmo
## lobby (quem ficou na frente tinha o tabuleiro mais forte, 28 pares
## por partida) e ainda prevê top 4 numa segunda cabeça.
##
## Ternária de nascença (QAT): durante o treino existem pesos latentes
## internos, mas o cálculo para frente já usa só -1/0/+1 vezes uma
## escala por linha, e o gradiente atravessa a quantização (STE).
## Não existe rede float neste pipeline, por decisão do usuário:
## a comparação é entre os degraus ternários e a baseline simples.
## Tamanho de peso não tem limite: é só informação no relatório.
##
## Split 80/20 por partida: a mesma partida nunca aparece no treino
## e no teste. Vocabulário montado só com o treino.

import std/[algorithm, json, math, os, sets, strformat, strutils, tables, times]
import extrator, metricas_ranking

# ---------- aleatório com semente fixa ----------
type Rng = object
  estado: uint64

proc proximo(r: var Rng): uint64 =
  r.estado = r.estado xor (r.estado shl 13)
  r.estado = r.estado xor (r.estado shr 7)
  r.estado = r.estado xor (r.estado shl 17)
  r.estado

proc uniforme(r: var Rng): float64 =
  (r.proximo() shr 11).float64 / 9007199254740992.0

proc normal(r: var Rng): float64 =
  let u1 = max(r.uniforme(), 1e-12)
  let u2 = r.uniforme()
  sqrt(-2.0 * ln(u1)) * cos(2.0 * PI * u2)

proc embaralhar[T](r: var Rng, s: var seq[T]) =
  for i in countdown(s.len - 1, 1):
    let j = int(r.uniforme() * (i + 1).float64)
    swap(s[i], s[j])

# ---------- dados codificados ----------
type
  Codificado = object
    placement: int
    nivel: int
    idx: seq[int]
    val: seq[float32]
    baseline: float64

  Lobby = array[8, Codificado]

proc codificar(tabuleiros: seq[Tabuleiro],
               vocab: Table[string, int]): Table[string, Lobby] =
  var porPartida = initTable[string, seq[Codificado]]()
  for t in tabuleiros:
    var c = Codificado(placement: t.placement, nivel: t.nivel,
      baseline: t.somaEstrelas.float64 + 0.5 * t.totalItens.float64 +
                t.nivel.float64)
    for i, nome in t.nomes:
      if vocab.hasKey(nome):
        c.idx.add vocab[nome]
        c.val.add t.valores[i]
    porPartida.mgetOrPut(t.matchId, @[]).add c
  for id, boards in porPartida:
    if boards.len == 8:
      var lobby: Lobby
      for i in 0 .. 7: lobby[i] = boards[i]
      result[id] = lobby

# ---------- rede ----------
type
  Rede = object
    d, h: int
    w1: seq[float32]  ## latente, h x d
    b1: seq[float32]
    w2: seq[float32]  ## latente, 2 x h
    b2: array[2, float32]
    # Adam
    m1, v1, m2, v2: seq[float32]
    mb1, vb1: seq[float32]
    mb2, vb2: array[2, float32]
    passo: int

proc novaRede(d, h: int, rng: var Rng): Rede =
  result = Rede(d: d, h: h)
  result.w1 = newSeq[float32](h * d)
  result.m1 = newSeq[float32](h * d)
  result.v1 = newSeq[float32](h * d)
  # Entrada esparsa com ~30 características ativas.
  let desvio1 = 1.0 / sqrt(30.0)
  for i in 0 ..< result.w1.len:
    result.w1[i] = (rng.normal() * desvio1).float32
  result.b1 = newSeq[float32](h)
  result.mb1 = newSeq[float32](h)
  result.vb1 = newSeq[float32](h)
  result.w2 = newSeq[float32](2 * h)
  result.m2 = newSeq[float32](2 * h)
  result.v2 = newSeq[float32](2 * h)
  let desvio2 = 1.0 / sqrt(h.float64)
  for i in 0 ..< result.w2.len:
    result.w2[i] = (rng.normal() * desvio2).float32

proc quantizarLinha(w: openArray[float32], inicio, n: int,
                    destino: var seq[float32], escala: var float32) =
  ## Estilo BitNet b1.58: escala = média dos módulos, peso vira
  ## -1/0/+1 vezes a escala.
  var soma = 0.0'f64
  for i in 0 ..< n: soma += abs(w[inicio + i].float64)
  escala = (soma / n.float64).float32
  if escala == 0: escala = 1e-6'f32
  for i in 0 ..< n:
    let q = clamp(round(w[inicio + i] / escala), -1.0'f32, 1.0'f32)
    destino[inicio + i] = q * escala

type Efetivos = object
  w1, w2: seq[float32]
  escala1: seq[float32]
  escala2: array[2, float32]

proc efetivos(r: Rede): Efetivos =
  result.w1 = newSeq[float32](r.w1.len)
  result.w2 = newSeq[float32](r.w2.len)
  result.escala1 = newSeq[float32](r.h)
  for linha in 0 ..< r.h:
    quantizarLinha(r.w1, linha * r.d, r.d, result.w1,
                   result.escala1[linha])
  for linha in 0 ..< 2:
    quantizarLinha(r.w2, linha * r.h, r.h, result.w2,
                   result.escala2[linha])

proc forward(r: Rede, ef: Efetivos, c: Codificado,
             oculto: var seq[float32]): array[2, float32] =
  for linha in 0 ..< r.h:
    var soma = r.b1[linha]
    let base = linha * r.d
    for k in 0 ..< c.idx.len:
      soma += ef.w1[base + c.idx[k]] * c.val[k]
    oculto[linha] = tanh(soma.float64).float32
  for saida in 0 ..< 2:
    var soma = r.b2[saida]
    let base = saida * r.h
    for linha in 0 ..< r.h:
      soma += ef.w2[base + linha] * oculto[linha]
    result[saida] = soma

proc sigmoide(x: float64): float64 = 1.0 / (1.0 + exp(-x))

type Metricas = object
  paresAcerto: float64
  paresMesmoNivel: float64
  nParesMesmoNivel: int
  aucTop4: float64
  maeColocacao: float64

proc avaliar(forcas: seq[array[8, float64]], lobbies: seq[Lobby],
             relatorio = true, forcasTop4: seq[array[8, float64]] = @[]): Metricas
proc forcasRede(r: Rede, lobbies: seq[Lobby],
                cabeca: int): seq[array[8, float64]]

proc treinar(r: var Rede, lobbies, validacao: seq[Lobby], epocas: int,
             rng: var Rng): tuple[perda: float64, melhorEpoca: int,
                                  validacaoPares: float64] =
  ## Mini-lotes de 32 partidas, com parada antecipada: guarda os
  ## pesos da época que foi melhor na validação (partidas separadas
  ## do treino e do teste) e restaura no fim. Sem isso a rede decora
  ## o treino e piora no teste, como vimos com 40 épocas.
  let lr = 0.01
  let decaimento = 1e-4
  var melhorVal = -1.0
  var semMelhora = 0
  var copiaW1, copiaB1, copiaW2: seq[float32]
  var copiaB2: array[2, float32]
  var ordem = newSeq[int](lobbies.len)
  for i in 0 ..< ordem.len: ordem[i] = i
  for epoca in 1 .. epocas:
    rng.embaralhar(ordem)
    var perdaTotal = 0.0
    var paresTotal = 0
    var inicio = 0
    while inicio < ordem.len:
      let fim = min(inicio + 32, ordem.len)
      let ef = r.efetivos()
      var g1 = newSeq[float32](r.w1.len)
      var gb1 = newSeq[float32](r.h)
      var g2 = newSeq[float32](r.w2.len)
      var gb2: array[2, float32]
      for oi in inicio ..< fim:
        let lobby = lobbies[ordem[oi]]
        var ocultos: array[8, seq[float32]]
        var saidas: array[8, array[2, float32]]
        for b in 0 .. 7:
          ocultos[b] = newSeq[float32](r.h)
          saidas[b] = r.forward(ef, lobby[b], ocultos[b])
        var dSaida: array[8, array[2, float64]]
        # Pares do lobby: quem ficou na frente deve ter força maior.
        for a in 0 .. 7:
          for b in 0 .. 7:
            if lobby[a].placement < lobby[b].placement:
              let dif = saidas[a][0].float64 - saidas[b][0].float64
              let p = sigmoide(dif)
              # Peso maior quando o vencedor ficou no topo:
              # não nivelar por baixo.
              let peso = 1.0 + 0.5 * (8 - lobby[a].placement).float64 / 7.0
              perdaTotal += peso * -ln(max(p, 1e-9))
              inc paresTotal
              let g = peso * (p - 1.0)
              dSaida[a][0] += g
              dSaida[b][0] -= g
        # Cabeça top 4.
        for b in 0 .. 7:
          let alvo = if lobby[b].placement <= 4: 1.0 else: 0.0
          let p = sigmoide(saidas[b][1].float64)
          dSaida[b][1] += 0.5 * (p - alvo)
        # Volta o gradiente.
        for b in 0 .. 7:
          var dOculto = newSeq[float64](r.h)
          for saida in 0 .. 1:
            gb2[saida] += dSaida[b][saida].float32
            let base = saida * r.h
            for linha in 0 ..< r.h:
              g2[base + linha] += (dSaida[b][saida] *
                ocultos[b][linha].float64).float32
              dOculto[linha] += dSaida[b][saida] *
                ef.w2[base + linha].float64
          for linha in 0 ..< r.h:
            let h = ocultos[b][linha].float64
            let dPre = dOculto[linha] * (1.0 - h * h)
            gb1[linha] += dPre.float32
            let base = linha * r.d
            for k in 0 ..< lobby[b].idx.len:
              g1[base + lobby[b].idx[k]] +=
                (dPre * lobby[b].val[k].float64).float32
      # Adam sobre os pesos latentes (STE: gradiente passa direto).
      inc r.passo
      let t = r.passo.float64
      let bc1 = 1.0 - pow(0.9, t)
      let bc2 = 1.0 - pow(0.999, t)
      let nLote = (fim - inicio).float64
      template adam(param, grad, m, v: var seq[float32], wd: float64) =
        let invLote = (1.0 / nLote).float32
        let lrF = lr.float32
        let wdF = wd.float32
        let bc1F = bc1.float32
        let bc2F = bc2.float32
        for i in 0 ..< param.len:
          let g = grad[i] * invLote + wdF * param[i]
          m[i] = 0.9'f32 * m[i] + 0.1'f32 * g
          v[i] = 0.999'f32 * v[i] + 0.001'f32 * g * g
          let mh = m[i] / bc1F
          let vh = v[i] / bc2F
          param[i] -= lrF * mh / (sqrt(vh.float64).float32 + 1e-8'f32)
      adam(r.w1, g1, r.m1, r.v1, decaimento)
      adam(r.w2, g2, r.m2, r.v2, decaimento)
      adam(r.b1, gb1, r.mb1, r.vb1, 0.0)
      for saida in 0 .. 1:
        let g = gb2[saida].float64 / nLote
        r.mb2[saida] = (0.9 * r.mb2[saida].float64 + 0.1 * g).float32
        r.vb2[saida] = (0.999 * r.vb2[saida].float64 +
          0.001 * g * g).float32
        r.b2[saida] = (r.b2[saida].float64 - lr *
          (r.mb2[saida].float64 / bc1) /
          (sqrt(r.vb2[saida].float64 / bc2) + 1e-8)).float32
      inicio = fim
    result.perda = perdaTotal / max(paresTotal, 1).float64
    if validacao.len > 0:
      let val = avaliar(forcasRede(r, validacao, 0), validacao, relatorio = false)
      if val.paresAcerto > melhorVal:
        melhorVal = val.paresAcerto
        result.melhorEpoca = epoca
        result.validacaoPares = val.paresAcerto
        copiaW1 = r.w1
        copiaB1 = r.b1
        copiaW2 = r.w2
        copiaB2 = r.b2
        semMelhora = 0
      else:
        inc semMelhora
        if semMelhora >= 6:
          break
  if copiaW1.len > 0:
    r.w1 = copiaW1
    r.b1 = copiaB1
    r.w2 = copiaW2
    r.b2 = copiaB2

# ---------- avaliação ----------
proc avaliar(forcas: seq[array[8, float64]], lobbies: seq[Lobby],
             relatorio: bool, forcasTop4: seq[array[8, float64]]): Metricas =
  ## A validação de checkpoint precisa apenas da acurácia dos pares.
  ## No relatório, use a cabeça top4 separada, sem repetir toda a avaliação.
  if forcas.len != lobbies.len or
      (forcasTop4.len != 0 and forcasTop4.len != lobbies.len):
    raise newException(ValueError, "Quantidade de scores e lobbies inconsistente")
  var acertos, pares = 0.0
  var acertosNivel, paresNivel = 0.0
  var erroColocacao = 0.0
  var nBoards = 0
  var aucPairs: seq[AucEntry] = @[]
  if relatorio:
    aucPairs = newSeqOfCap[AucEntry](lobbies.len * 8)
  for li, lobby in lobbies:
    # The pair-only checkpoint path must reject invalid predictions too.
    requireFiniteScores(forcas[li])
    if forcasTop4.len > 0: requireFiniteScores(forcasTop4[li])
    if relatorio:
      var placements: array[8, int]
      for b in 0 .. 7:
        placements[b] = lobby[b].placement
        let score = if forcasTop4.len > 0: forcasTop4[li][b] else: forcas[li][b]
        aucPairs.add((score: score, positive: placements[b] <= 4))
      erroColocacao += placementErrorSum(forcas[li], placements)
      nBoards += 8
    for a in 0 .. 7:
      for b in 0 .. 7:
        if lobby[a].placement < lobby[b].placement:
          pares += 1.0
          let acertou = if forcas[li][a] > forcas[li][b]: 1.0
                        elif forcas[li][a] == forcas[li][b]: 0.5
                        else: 0.0
          acertos += acertou
          if lobby[a].nivel == lobby[b].nivel:
            paresNivel += 1.0
            acertosNivel += acertou
  result.paresAcerto = if pares > 0: acertos / pares else: 0.0
  result.paresMesmoNivel = if paresNivel > 0: acertosNivel / paresNivel else: 0.0
  result.nParesMesmoNivel = int(paresNivel)
  if relatorio:
    result.maeColocacao = if nBoards > 0: erroColocacao / nBoards.float64 else: 0.0
    result.aucTop4 = rankAuc(aucPairs)

proc forcasRede(r: Rede, lobbies: seq[Lobby],
                cabeca: int): seq[array[8, float64]] =
  let ef = r.efetivos()
  var oculto = newSeq[float32](r.h)
  for lobby in lobbies:
    var f: array[8, float64]
    for b in 0 .. 7:
      f[b] = r.forward(ef, lobby[b], oculto)[cabeca].float64
    result.add f

proc forcasBaseline(lobbies: seq[Lobby]): seq[array[8, float64]] =
  for lobby in lobbies:
    var f: array[8, float64]
    for b in 0 .. 7: f[b] = lobby[b].baseline
    result.add f

# ---------- pesos ternários empacotados ----------
proc empacotarTernario(r: Rede): string =
  ## 5 pesos ternários por byte (3^5 = 243 < 256): 1,6 bit por peso.
  let ef = r.efetivos()
  var trits: seq[int] = @[]
  for linha in 0 ..< r.h:
    for i in 0 ..< r.d:
      let v = ef.w1[linha * r.d + i]
      trits.add(if v > 0: 2 elif v < 0: 0 else: 1)
  for linha in 0 ..< 2:
    for i in 0 ..< r.h:
      let v = ef.w2[linha * r.h + i]
      trits.add(if v > 0: 2 elif v < 0: 0 else: 1)
  result = newString((trits.len + 4) div 5)
  for grupo in 0 ..< result.len:
    var byte = 0
    var potencia = 1
    for k in 0 ..< 5:
      let idx = grupo * 5 + k
      let trit = if idx < trits.len: trits[idx] else: 1
      byte += trit * potencia
      potencia *= 3
    result[grupo] = char(byte)

proc salvarPesos(r: Rede, vocab: Table[string, int], caminho: string) =
  let ef = r.efetivos()
  var nomes = newSeq[string](vocab.len)
  for nome, idx in vocab: nomes[idx] = nome
  let cabecalho = %*{
    "formato": "julgadora-ternaria-tft-v1",
    "entrada": r.d, "oculto": r.h,
    "escala1": ef.escala1, "escala2": ef.escala2,
    "b1": r.b1, "b2": r.b2,
    "vocabulario": nomes}
  writeFile(caminho, $cabecalho & "\n" & empacotarTernario(r))

# ---------- programa ----------
when isMainModule and not defined(trainerTestInclude):
  var dirDataset = "../dataset/partidas"
  var dirSaida = "."
  var epocas = 30
  var tamanhos = @[512, 1024, 2048, 4096, 8192]
  var i = 1
  while i <= paramCount():
    case paramStr(i)
    of "--dataset": inc i; dirDataset = paramStr(i)
    of "--saida": inc i; dirSaida = paramStr(i)
    of "--epocas": inc i; epocas = parseInt(paramStr(i))
    of "--oculto":
      inc i
      tamanhos = if paramStr(i) == "todos":
                   @[512, 1024, 2048, 4096, 8192]
                 else: @[parseInt(paramStr(i))]
    else:
      stderr.writeLine("Uso: treinar [--dataset DIR] [--saida DIR] " &
        "[--epocas N] [--oculto 512|1024|2048|4096|8192|todos]")
      quit(1)
    inc i

  let (tabuleiros, partidas, puladas) = extrair(dirDataset)
  echo &"Dataset: {partidas} partidas ranked, {tabuleiros.len} " &
       &"tabuleiros (puladas: {puladas})"
  if partidas < 20:
    stderr.writeLine("Dataset pequeno demais para split 80/20.")
    quit(2)

  # Split 80/20 por partida, semente fixa.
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
  let idsTeste = ids[0 ..< nTeste].toHashSet()
  var treinoBruto, testeBruto: seq[Tabuleiro] = @[]
  for t in tabuleiros:
    if t.matchId in idsTeste: testeBruto.add t
    else: treinoBruto.add t

  # Vocabulário só do treino.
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
  # Validação sai do treino (15%), só para a parada antecipada.
  var rngVal = Rng(estado: 999)
  var idxTreino = newSeq[int](lobbiesTreino.len)
  for i in 0 ..< idxTreino.len: idxTreino[i] = i
  rngVal.embaralhar(idxTreino)
  let nVal = max(1, lobbiesTreino.len * 15 div 100)
  var lobbiesVal, lobbiesTreinoReal: seq[Lobby] = @[]
  for pos, idx in idxTreino:
    if pos < nVal: lobbiesVal.add lobbiesTreino[idx]
    else: lobbiesTreinoReal.add lobbiesTreino[idx]
  echo &"Split: {lobbiesTreinoReal.len} partidas de treino, " &
       &"{lobbiesVal.len} de validação, {lobbiesTeste.len} de teste " &
       &"({lobbiesTeste.len * 28} pares)"
  echo &"Dimensão da entrada: {d} características"

  let base = avaliar(forcasBaseline(lobbiesTeste), lobbiesTeste)
  echo &"Baseline simples (estrelas + itens + nível): " &
       &"pares {base.paresAcerto * 100:.1f}%, " &
       &"mesmo nível {base.paresMesmoNivel * 100:.1f}% ({base.nParesMesmoNivel} pares), " &
       &"AUC top4 {base.aucTop4:.3f}, " &
       &"erro médio de colocação {base.maeColocacao:.2f}"

  createDir(dirSaida)
  for h in tamanhos:
    let inicioTreino = epochTime()
    var rngT = Rng(estado: 1234)
    var ternaria = novaRede(d, h, rngT)
    var rngTreinoT = Rng(estado: 777)
    let resultado = ternaria.treinar(lobbiesTreinoReal, lobbiesVal,
                                     epocas, rngTreinoT)
    let perdaT = resultado.perda
    let segundosTreino = epochTime() - inicioTreino

    let mT = avaliar(forcasRede(ternaria, lobbiesTeste, 0), lobbiesTeste,
                     forcasTop4 = forcasRede(ternaria, lobbiesTeste, 1))
    let aucT = mT.aucTop4

    let caminhoPesos = dirSaida / &"pesos_ternario_{h}.bin"
    ternaria.salvarPesos(vocab, caminhoPesos)
    let kbPesos = getFileSize(caminhoPesos).float64 / 1024.0
    let kbTeorico = (d * h + 2 * h).float64 * 1.58 / 8.0 / 1024.0

    # Tempo de julgamento: repete o teste várias vezes.
    let ef = ternaria.efetivos()
    var oculto = newSeq[float32](h)
    let inicioTempo = epochTime()
    var repeticoes = 0
    while epochTime() - inicioTempo < 0.5:
      for lobby in lobbiesTeste:
        for b in 0 .. 7:
          discard ternaria.forward(ef, lobby[b], oculto)
      inc repeticoes
    let msPorTabuleiro = (epochTime() - inicioTempo) * 1000.0 /
      (repeticoes * lobbiesTeste.len * 8).float64

    echo &"Oculto {h} (melhor época {resultado.melhorEpoca} de até " &
         &"{epocas}, validação {resultado.validacaoPares * 100:.1f}%, " &
         &"treino {segundosTreino:.1f}s):"
    echo &"  ternária: pares {mT.paresAcerto * 100:.1f}%, " &
         &"mesmo nível {mT.paresMesmoNivel * 100:.1f}% ({mT.nParesMesmoNivel} pares), " &
         &"AUC top4 {aucT:.3f}, erro colocação {mT.maeColocacao:.2f}, " &
         &"perda treino {perdaT:.3f}"
    echo &"  pesos: {int(round(kbPesos))} KB no arquivo " &
         &"(teórico 1,58 bit/peso: {int(round(kbTeorico))} KB), " &
         &"julgamento {msPorTabuleiro:.3f} ms/tabuleiro"
    echo &"  salvo em {caminhoPesos}"
