## Extrator de características dos tabuleiros de TFT.
##
## Lê as partidas baixadas pelo coletor (JSON cru da Riot embrulhado)
## e transforma cada tabuleiro final num vetor esparso de nomes +
## valores: unidade por estrela, itens, sinergias com tier, augments
## (quando o set tem) e nível.
##
## Campos que vazam o resultado ficam FORA de propósito:
## gold_left, last_round, players_eliminated,
## total_damage_to_players e puuid. Se entrassem, a rede decoraria
## o placar em vez de aprender força de tabuleiro.

import std/[algorithm, json, os, sets, strformat, strutils, tables]

type
  Tabuleiro* = object
    matchId*: string
    eloSemente*: string
    placement*: int        ## 1..8, o rótulo (nunca entra como característica)
    nivel*: int
    somaEstrelas*: int
    totalItens*: int
    nomes*: seq[string]    ## características ativas
    valores*: seq[float32] ## valor de cada característica, mesma ordem

proc campo(p: JsonNode, nome: string): JsonNode =
  ## getOrDefault devolve nil para campo ausente e a API manda
  ## augments como null neste set. Ausente/null vira lista vazia,
  ## que lê 0/"" nos escalares e itera zero vezes nas listas.
  if p.kind == JObject and p.hasKey(nome) and p[nome].kind != JNull:
    p[nome]
  else:
    newJArray()

proc caracteristicas(p: JsonNode, t: var Tabuleiro) =
  let nivel = p.campo("level").getInt()
  t.nivel = nivel
  t.nomes.add &"L:{nivel}"
  t.valores.add 1.0'f32

  var contagemItens = initTable[string, int]()
  var nUnidades, somaEstrelas, totalItens, carries = 0
  for u in p.campo("units"):
    let id = u.campo("character_id").getStr()
    if id.len == 0: continue
    let estrela = clamp(u.campo("tier").getInt(), 1, 3)
    inc nUnidades
    somaEstrelas += estrela
    t.nomes.add &"U:{id}:{estrela}"
    t.valores.add 1.0'f32
    var itensNaUnidade = 0
    for item in u.campo("itemNames"):
      let nome = item.getStr()
      if nome.len == 0: continue
      contagemItens[nome] = contagemItens.getOrDefault(nome, 0) + 1
      inc totalItens
      inc itensNaUnidade
    if itensNaUnidade >= 3: inc carries
  for nome, n in contagemItens:
    t.nomes.add &"I:{nome}"
    t.valores.add n.float32
  t.somaEstrelas = somaEstrelas
  t.totalItens = totalItens

  for tr in p.campo("traits"):
    let nome = tr.campo("name").getStr()
    if nome.len == 0: continue
    let numUnidades = tr.campo("num_units").getInt()
    let tier = tr.campo("tier_current").getInt()
    if numUnidades > 0:
      t.nomes.add &"TQ:{nome}"
      t.valores.add min(numUnidades.float32 / 6.0'f32, 1.0'f32)
    if tier > 0:
      t.nomes.add &"T:{nome}:{tier}"
      t.valores.add 1.0'f32

  let augments = p.campo("augments")
  if augments.kind == JArray:
    for a in augments:
      let nome = a.getStr()
      if nome.len > 0:
        t.nomes.add &"A:{nome}"
        t.valores.add 1.0'f32

  # Resumo numérico do tabuleiro, sempre presente.
  for (nome, valor) in [("N:unidades", nUnidades.float32 / 10.0'f32),
                        ("N:estrelas", somaEstrelas.float32 / 24.0'f32),
                        ("N:itens", totalItens.float32 / 18.0'f32),
                        ("N:carry3", carries.float32 / 3.0'f32),
                        ("N:nivel", nivel.float32 / 10.0'f32)]:
    t.nomes.add nome
    t.valores.add valor

proc extrair*(dirPartidas: string): tuple[tabuleiros: seq[Tabuleiro],
                                           partidas: int, puladas: int] =
  ## Só partidas ranked (fila 1100) com 8 participantes entram.
  var arquivos: seq[string] = @[]
  for caminho in walkFiles(dirPartidas / "*.json"):
    arquivos.add caminho
  arquivos.sort()
  for caminho in arquivos:
    var embrulho: JsonNode
    try:
      embrulho = parseJson(readFile(caminho))
    except CatchableError:
      inc result.puladas
      continue
    let info = embrulho.campo("dados").campo("info")
    if info.campo("queue_id").getInt() != 1100:
      inc result.puladas
      continue
    let participantes = info.campo("participants")
    if participantes.kind != JArray or participantes.len != 8:
      inc result.puladas
      continue
    inc result.partidas
    for p in participantes:
      var t = Tabuleiro(
        matchId: embrulho.campo("match_id").getStr(),
        eloSemente: embrulho.campo("elo_semente").getStr(),
        placement: p.campo("placement").getInt())
      caracteristicas(p, t)
      result.tabuleiros.add t

when isMainModule:
  let dir = if paramCount() >= 1: paramStr(1)
            else: "../dataset/partidas"
  let (tabuleiros, partidas, puladas) = extrair(dir)
  var vocab = initHashSet[string]()
  var porPrefixo = initTable[string, int]()
  var comAugment = 0
  for t in tabuleiros:
    var temAugment = false
    for nome in t.nomes:
      if nome notin vocab:
        vocab.incl nome
        let prefixo = nome.split(':', 1)[0]
        porPrefixo[prefixo] = porPrefixo.getOrDefault(prefixo, 0) + 1
      if nome.startsWith("A:"): temAugment = true
    if temAugment: inc comAugment
  echo &"Partidas ranked lidas: {partidas} (puladas: {puladas})"
  echo &"Tabuleiros: {tabuleiros.len}"
  echo &"Vocabulário total: {vocab.len} características"
  for prefixo in ["U", "I", "T", "TQ", "A", "L", "N"]:
    if porPrefixo.hasKey(prefixo):
      echo &"  {prefixo}: {porPrefixo[prefixo]}"
  echo &"Tabuleiros com augment na API: {comAugment}"
