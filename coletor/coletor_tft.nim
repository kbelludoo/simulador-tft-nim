## Coletor de partidas de TFT pela API oficial da Riot.
##
## Desenho (2026-12-30, estudo da IA ternária de TFT):
## - Sementes só do topo: Challenger, Grão-Mestre e Mestre. Nada de
##   coletar elo baixo para "fazer volume": a rede não pode nivelar
##   por baixo. Cada partida guarda de qual elo veio a semente.
## - Limite oficial da chave dev/pessoal: 20 pedidos/s e 100 pedidos
##   a cada 2 min por região. O coletor trabalha com margem: no máximo
##   90 pedidos a cada 2 min por host, um pedido a cada ~1,35 s.
## - Retomável: partida já baixada nunca é baixada de novo; pode parar
##   e continuar que ele segue de onde parou.
## - A chave nunca aparece em log nem em arquivo. Ela vem da variável
##   RIOT_API_KEY (uso no PC) ou do cofre de Muse (--cofre), de onde
##   sai só um substituto (hsurr:...) que o sistema troca pela chave
##   real no pedido aprovado.

import std/[httpclient, json, os, sets, strformat, strutils, tables, times]
when defined(posix):
  import std/posix

const Agente = "coletor-tft-nim/0.1 (uso pessoal, estudo IA ternaria)"

let IntervaloMinimoMs = block:
  ## ~44 pedidos/min por host, abaixo dos 50/min do limite oficial.
  ## A variável só existe para o teste local não esperar de verdade.
  let v = getEnv("COLETOR_INTERVALO_MS")
  if v.len > 0: parseInt(v) else: 1350

type
  Config = object
    saida: string
    plataforma: string   ## ex.: br1
    cluster: string      ## ex.: americas
    maxPartidas: int
    maxMinutos: int
    cofre: string        ## nome da credencial no cofre, "" = usar env
    basePlataforma: string ## sobrescreve host (teste local)
    baseCluster: string

  Coletor = object
    cfg: Config
    chave: string
    recusasSeguidas: int
    ultimoPedido: Table[string, float]
    pedidos: int
    baixadas: int
    falhas: int
    inicio: float

proc agora(): float = epochTime()

proc dormirAte(c: var Coletor, host: string) =
  ## Respeita o intervalo mínimo entre pedidos ao mesmo host.
  let ultimo = c.ultimoPedido.getOrDefault(host, 0.0)
  let espera = ultimo + IntervaloMinimoMs.float / 1000.0 - agora()
  if espera > 0:
    sleep(int(espera * 1000))
  c.ultimoPedido[host] = agora()

when defined(posix):
  proc chaveDoCofre(nome: string): string

proc hostDe(url: string): string =
  let semEsquema = url.split("://", 1)[^1]
  semEsquema.split('/', 1)[0]

proc buscar(c: var Coletor, url: string): tuple[codigo: int, corpo: string] =
  ## GET com limite de ritmo, espera em 429 e nova tentativa em 5xx.
  ## 401/403 param tudo: é chave expirada ou sem permissão, insistir
  ## só queima a janela.
  var tentativa = 0
  while true:
    inc tentativa
    c.dormirAte(hostDe(url))
    inc c.pedidos
    # No ambiente de Muse a saída passa por um proxy (é ele que troca o
    # substituto do cofre pela chave real). No PC, sem proxy, vai direto.
    var proxy: Proxy = nil
    let proxyEnv = getEnv("https_proxy", getEnv("HTTPS_PROXY"))
    if proxyEnv.len > 0 and not hostDe(url).startsWith("127.0.0.1"):
      let semEsquema = proxyEnv.split("://", 1)[^1]
      if '@' in semEsquema:
        let partes = semEsquema.rsplit('@', 1)
        proxy = newProxy("http://" & partes[1], partes[0])
      else:
        proxy = newProxy(proxyEnv)
    let cliente = newHttpClient(timeout = 30_000, userAgent = Agente,
                                proxy = proxy)
    cliente.headers = newHttpHeaders({
      "X-Riot-Token": c.chave,
      "Accept": "application/json"})
    try:
      let resp = cliente.get(url)
      let codigo = resp.code.int
      let corpo = resp.body
      if codigo == 200:
        c.recusasSeguidas = 0
        return (codigo, corpo)
      if codigo == 401 or codigo == 403:
        # No cofre de Muse o substituto da chave vence em poucos
        # minutos: renova e tenta de novo. Chave de verdade expirada
        # continua recusando, e aí para depois de 5 renovações.
        inc c.recusasSeguidas
        if c.cfg.cofre.len > 0 and c.recusasSeguidas <= 5:
          when defined(posix):
            stderr.writeLine("Chave recusada, renovando o acesso do cofre...")
            c.chave = chaveDoCofre(c.cfg.cofre)
            sleep(2000)
            continue
        stderr.writeLine(&"ERRO {codigo}: chave recusada (expirada ou sem permissao). Parando.")
        quit(2)
      if codigo == 429:
        var espera = 10
        if resp.headers.hasKey("Retry-After"):
          espera = parseInt(resp.headers["Retry-After", 0].strip()) + 1
        stderr.writeLine(&"Limite atingido (429), esperando {espera}s...")
        sleep(espera * 1000)
        continue
      if codigo >= 500 and tentativa <= 3:
        sleep(tentativa * 2000)
        continue
      return (codigo, corpo)
    except CatchableError as e:
      if tentativa <= 3:
        stderr.writeLine(&"Falha de rede ({e.msg}), nova tentativa {tentativa}...")
        sleep(tentativa * 2000)
        continue
      raise
    finally:
      cliente.close()

proc puuidsDoTopo(c: var Coletor): seq[tuple[puuid, elo: string]] =
  ## Sementes: Challenger, Grão-Mestre e Mestre da plataforma.
  ## A ordem importa: Challenger primeiro, é o teto que queremos.
  for (rota, elo) in [("challenger", "challenger"),
                      ("grandmaster", "grandmaster"),
                      ("master", "master")]:
    let url = &"{c.cfg.basePlataforma}/tft/league/v1/{rota}"
    let (codigo, corpo) = c.buscar(url)
    if codigo != 200:
      stderr.writeLine(&"Aviso: lista {rota} respondeu {codigo}, seguindo sem ela.")
      continue
    let dados = parseJson(corpo)
    var n = 0
    for entrada in dados.getOrDefault("entries"):
      let puuid = entrada.getOrDefault("puuid").getStr()
      if puuid.len > 0:
        result.add (puuid, elo)
        inc n
    echo &"Sementes {elo}: {n} jogadores"

proc idsDePartidas(c: var Coletor, puuid: string): seq[string] =
  let url = &"{c.cfg.baseCluster}/tft/match/v1/matches/by-puuid/{puuid}/ids?start=0&count=100"
  let (codigo, corpo) = c.buscar(url)
  if codigo != 200:
    inc c.falhas
    return @[]
  for item in parseJson(corpo):
    result.add item.getStr()

proc caminhoPartida(cfg: Config, id: string): string =
  cfg.saida / "partidas" / (id & ".json")

proc jaTem(cfg: Config, id: string): bool =
  fileExists(caminhoPartida(cfg, id))

proc baixarPartida(c: var Coletor, id, eloSemente: string): bool =
  if jaTem(c.cfg, id):
    return false
  let url = &"{c.cfg.baseCluster}/tft/match/v1/matches/{id}"
  let (codigo, corpo) = c.buscar(url)
  if codigo != 200:
    inc c.falhas
    return false
  # Guarda o JSON cru da Riot mais a origem, sem mexer nos dados.
  let embrulho = %*{
    "match_id": id,
    "elo_semente": eloSemente,
    "coletado_em": now().format("yyyy-MM-dd'T'HH:mm:ss"),
    "dados": parseJson(corpo)}
  writeFile(caminhoPartida(c.cfg, id), $embrulho)
  inc c.baixadas
  true

proc tempoEsgotado(c: Coletor): bool =
  c.cfg.maxMinutos > 0 and (agora() - c.inicio) > c.cfg.maxMinutos.float * 60.0

proc coletar(cfg: Config, chave: string) =
  createDir(cfg.saida / "partidas")
  var c = Coletor(cfg: cfg, chave: chave, inicio: agora())
  let sementes = c.puuidsDoTopo()
  if sementes.len == 0:
    stderr.writeLine("Nenhuma semente encontrada. A chave vale para TFT nesta regiao?")
    quit(3)
  var vistos = initHashSet[string]()
  var fila: seq[tuple[id, elo: string]] = @[]
  var idxSemente = 0
  while c.baixadas < cfg.maxPartidas and not c.tempoEsgotado():
    if fila.len == 0:
      if idxSemente >= sementes.len:
        echo "Sementes esgotadas."
        break
      let (puuid, elo) = sementes[idxSemente]
      inc idxSemente
      for id in c.idsDePartidas(puuid):
        if id notin vistos:
          vistos.incl id
          if not jaTem(cfg, id):
            fila.add (id, elo)
      continue
    let (id, elo) = fila.pop()
    discard c.baixarPartida(id, elo)
    if c.baixadas > 0 and c.baixadas mod 50 == 0:
      let minutos = (agora() - c.inicio) / 60.0
      let ritmo = if minutos > 0: c.baixadas.float / minutos else: 0.0
      echo &"Baixadas {c.baixadas} partidas ({c.baixadas * 8} tabuleiros) " &
           &"em {minutos:.1f} min, ritmo {ritmo:.0f}/min, pedidos {c.pedidos}, falhas {c.falhas}"
  let minutos = (agora() - c.inicio) / 60.0
  echo &"Fim: {c.baixadas} partidas novas ({c.baixadas * 8} tabuleiros), " &
       &"{c.pedidos} pedidos, {c.falhas} falhas, {minutos:.1f} min."
  echo &"Dataset em {cfg.saida / \"partidas\"}"

when defined(posix):
  proc chaveDoCofre(nome: string): string =
    ## Pede ao cofre local o substituto da credencial (hsurr:...).
    ## A chave real nunca passa por este programa.
    let caminho = getEnv("JARVIS_AUTHD_SOCK", "/run/hatch/auth/authd.sock")
    let corpo = $(%*{"name": nome})
    let pedido = "POST /v1/credentials/surrogate HTTP/1.1\r\n" &
      "Host: authd.local\r\nContent-Type: application/json\r\n" &
      &"Content-Length: {corpo.len}\r\nConnection: close\r\n\r\n" & corpo
    var endereco: Sockaddr_un
    endereco.sun_family = AF_UNIX.TSa_Family
    if caminho.len >= endereco.sun_path.len:
      raise newException(IOError, "caminho do cofre longo demais")
    copyMem(addr endereco.sun_path[0], unsafeAddr caminho[0], caminho.len)
    let sock = socket(AF_UNIX, SOCK_STREAM, 0)
    if sock.int < 0:
      raise newException(IOError, "nao consegui abrir o socket do cofre")
    defer: discard close(sock)
    if connect(sock, cast[ptr Sockaddr](addr endereco),
               SockLen(sizeof(endereco))) != 0:
      raise newException(IOError, "nao consegui falar com o cofre em " & caminho)
    if send(sock, unsafeAddr pedido[0], pedido.len, 0) != pedido.len:
      raise newException(IOError, "falha enviando pedido ao cofre")
    var resposta = ""
    var buf: array[8192, char]
    while true:
      let n = recv(sock, addr buf[0], buf.len, 0)
      if n <= 0: break
      let antigo = resposta.len
      resposta.setLen(antigo + n)
      copyMem(addr resposta[antigo], addr buf[0], n)
    let partes = resposta.split("\r\n\r\n", 1)
    if partes.len < 2:
      raise newException(IOError, "resposta do cofre veio malformada")
    let dados = parseJson(partes[1])
    for entrada in dados.getOrDefault("credentials"):
      if entrada.getOrDefault("name").getStr() == "access_token":
        let substituto = entrada.getOrDefault("surrogate").getStr()
        if substituto.startsWith("hsurr:"):
          return substituto
    raise newException(IOError, "cofre nao devolveu substituto para " & nome)

proc uso() =
  echo """Uso:
  coletor_tft coletar [--saida DIR] [--plataforma br1] [--cluster americas]
                      [--max-partidas N] [--max-minutos N] [--cofre custom.riot-tft]

Sem --cofre, a chave vem da variavel RIOT_API_KEY (nunca de argumento,
para nao ficar no historico do terminal)."""
  quit(1)

when isMainModule:
  var cfg = Config(
    saida: "dataset-tft",
    plataforma: "br1",
    cluster: "americas",
    maxPartidas: 100_000,
    maxMinutos: 0,
    cofre: "")
  let args = commandLineParams()
  if args.len == 0 or args[0] != "coletar":
    uso()
  var i = 1
  while i < args.len:
    let a = args[i]
    proc valor(): string =
      inc i
      if i >= args.len: uso()
      args[i]
    case a
    of "--saida": cfg.saida = valor()
    of "--plataforma": cfg.plataforma = valor()
    of "--cluster": cfg.cluster = valor()
    of "--max-partidas": cfg.maxPartidas = parseInt(valor())
    of "--max-minutos": cfg.maxMinutos = parseInt(valor())
    of "--cofre": cfg.cofre = valor()
    of "--base-plataforma": cfg.basePlataforma = valor()
    of "--base-cluster": cfg.baseCluster = valor()
    else: uso()
    inc i
  if cfg.basePlataforma.len == 0:
    cfg.basePlataforma = &"https://{cfg.plataforma}.api.riotgames.com"
  if cfg.baseCluster.len == 0:
    cfg.baseCluster = &"https://{cfg.cluster}.api.riotgames.com"
  var chave = ""
  if cfg.cofre.len > 0:
    when defined(posix):
      chave = chaveDoCofre(cfg.cofre)
    else:
      stderr.writeLine("--cofre so funciona no ambiente de Muse; no PC use RIOT_API_KEY.")
      quit(1)
  else:
    chave = getEnv("RIOT_API_KEY")
    if chave.len == 0:
      stderr.writeLine("Falta a chave: defina RIOT_API_KEY ou use --cofre.")
      quit(1)
  coletar(cfg, chave)
