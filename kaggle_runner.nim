## Conector Kaggle em Nim puro (zero dependencias externas, zero Python).
## Le credenciais de ~/.kaggle/kaggle.json sem gravar nem exibir a chave.

import std/[os, osproc, json, parseopt, strutils, base64, streams]

const
  KaggleBase = "https://www.kaggle.com/api/v1"
  CurlBin = when defined(windows): "curl.exe" else: "curl"

type
  KaggleCreds = object
    username: string
    key: string

proc loadCreds(): KaggleCreds =
  let homeDir = getHomeDir()
  let credPath = homeDir / ".kaggle" / "kaggle.json"
  if not fileExists(credPath):
    raise newException(IOError, "Arquivo nao encontrado: " & credPath)
  let j = parseJson(readFile(credPath))
  result.username = j["username"].getStr()
  result.key = j["key"].getStr()
  if result.username.len == 0 or result.key.len == 0:
    raise newException(ValueError, "kaggle.json invalido (username/key vazios).")

proc curlRequest(creds: KaggleCreds, methodName, url: string, bodyJson = ""): tuple[code: int, body: string] =
  let authB64 = encode(creds.username & ":" & creds.key)
  let tmpBody = if bodyJson.len > 0: getTempDir() / "kaggle_req_body.json" else: ""
  let tmpOut = getTempDir() / "kaggle_res_body.json"
  if tmpBody.len > 0:
    writeFile(tmpBody, bodyJson)
  defer:
    if tmpBody.len > 0 and fileExists(tmpBody):
      removeFile(tmpBody)
    if fileExists(tmpOut):
      removeFile(tmpOut)

  var args = @["-sS", "-K", "-", "-X", methodName, "-o", tmpOut, "-w", "%{http_code}", url]
  if tmpBody.len > 0:
    args.add("-H")
    args.add("Content-Type: application/json")
    args.add("--data-binary")
    args.add("@" & tmpBody)

  var p = startProcess(CurlBin, args = args, options = {poUsePath, poStdErrToStdOut})
  let stdinStream = p.inputStream
  stdinStream.writeLine("header = \"Authorization: Basic " & authB64 & "\"")
  stdinStream.flush()
  stdinStream.close()

  let codeStr = p.outputStream.readAll().strip()
  discard p.waitForExit()
  p.close()

  result.code = try: parseInt(codeStr) except ValueError: 0
  result.body = if fileExists(tmpOut): readFile(tmpOut) else: ""

proc downloadFile(url, destPath: string): int =
  var p = startProcess(CurlBin, args = @["-fsSL", "-o", destPath, url], options = {poUsePath, poStdErrToStdOut})
  let exitCode = p.waitForExit()
  p.close()
  exitCode

proc cmdListar(creds: KaggleCreds) =
  let res = curlRequest(creds, "GET", KaggleBase & "/kernels/list?user=" & creds.username & "&pageSize=50")
  echo "HTTP ", res.code
  if res.code != 200:
    stderr.writeLine res.body
    quit(1)
  let arr = parseJson(res.body)
  echo "Kernels na conta ", creds.username, ": ", arr.len
  for item in arr:
    echo "  - ", item.getOrDefault("ref").getStr(), " | ", item.getOrDefault("title").getStr()

proc cmdPush(creds: KaggleCreds, jobDir, slug: string) =
  let metaPath = jobDir / "kernel-metadata.json"
  if not fileExists(metaPath):
    stderr.writeLine "Erro: metadata nao encontrada em " & metaPath
    quit(2)
  let meta = parseJson(readFile(metaPath))
  let codeFile = meta.getOrDefault("code_file").getStr()
  let scriptPath = jobDir / codeFile
  if codeFile.len == 0 or not fileExists(scriptPath):
    stderr.writeLine "Erro: arquivo de codigo nao encontrado em " & scriptPath
    quit(2)
  let codeText = readFile(scriptPath)
  let idVal = meta.getOrDefault("id").getStr(creds.username & "/" & slug)

  let payload = %*{
    "slug": idVal,
    "newTitle": meta.getOrDefault("title").getStr("TFT Julgadora Ternaria"),
    "text": codeText,
    "language": meta.getOrDefault("language").getStr(),
    "kernelType": meta.getOrDefault("kernel_type").getStr("script"),
    "isPrivate": meta.getOrDefault("is_private").getBool(true),
    "enableGpu": meta.getOrDefault("enable_gpu").getBool(true),
    "enableTpu": meta.getOrDefault("enable_tpu").getBool(false),
    "enableInternet": meta.getOrDefault("enable_internet").getBool(true),
    "datasetDataSources": meta.getOrDefault("dataset_sources"),
    "competitionDataSources": meta.getOrDefault("competition_sources"),
    "kernelDataSources": meta.getOrDefault("kernel_sources")
  }
  let res = curlRequest(creds, "POST", KaggleBase & "/kernels/push", $payload)
  echo "HTTP ", res.code
  echo res.body
  if res.code < 200 or res.code >= 300:
    quit(1)

proc cmdStatus(creds: KaggleCreds, slug: string) =
  let url = KaggleBase & "/kernels/status?userName=" & creds.username & "&kernelSlug=" & slug
  let res = curlRequest(creds, "GET", url)
  echo "HTTP ", res.code
  echo res.body
  if res.code != 200:
    quit(1)

proc cmdBaixar(creds: KaggleCreds, slug, saidaDir: string) =
  createDir(saidaDir)
  let url = KaggleBase & "/kernels/output?userName=" & creds.username & "&kernelSlug=" & slug
  let res = curlRequest(creds, "GET", url)
  echo "HTTP ", res.code
  if res.code != 200:
    stderr.writeLine res.body
    quit(1)
  let j = parseJson(res.body)
  let files = j.getOrDefault("files")
  if files.isNil or files.kind != JArray or files.len == 0:
    echo "Nenhum arquivo de saida disponivel ainda."
    return
  for f in files:
    let fname = extractFilename(f.getOrDefault("fileName").getStr("saida.bin"))
    let furl = f.getOrDefault("url").getStr()
    if furl.len == 0: continue
    let dest = saidaDir / fname
    let rc = downloadFile(furl, dest)
    if rc == 0:
      echo "Baixado: ", dest
    else:
      stderr.writeLine "Falha ao baixar: " & fname & " (rc=" & $rc & ")"

proc printUsage() =
  echo "Uso: kaggle_runner --cmd:<listar|push|status|baixar> [--slug:tft-julgadora-ternaria] [--dir:kaggle_job] [--saida:pesos]"
  echo "Nota: treino oficial da julgadora ternaria em Nim puro esta em treino/treinar.nim."

proc main() =
  var cmd = "listar"
  var slug = "tft-julgadora-ternaria"
  var jobDir = "kaggle_job"
  var saidaDir = "pesos"

  var p = initOptParser(commandLineParams())
  while true:
    p.next()
    case p.kind
    of cmdEnd: break
    of cmdLongOption, cmdShortOption:
      case p.key.toLowerAscii()
      of "cmd", "c": cmd = p.val.toLowerAscii()
      of "slug", "s": slug = p.val
      of "dir", "d": jobDir = p.val
      of "saida", "o": saidaDir = p.val
      of "help", "h":
        printUsage()
        quit(0)
      else:
        stderr.writeLine "Opcao desconhecida: " & p.key
        printUsage()
        quit(2)
    of cmdArgument:
      cmd = p.key.toLowerAscii()

  let creds = loadCreds()
  case cmd
  of "listar": cmdListar(creds)
  of "push": cmdPush(creds, jobDir, slug)
  of "status": cmdStatus(creds, slug)
  of "baixar": cmdBaixar(creds, slug, saidaDir)
  else:
    stderr.writeLine "Comando desconhecido: " & cmd
    printUsage()
    quit(2)

main()
