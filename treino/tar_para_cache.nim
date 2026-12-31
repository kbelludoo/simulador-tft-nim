## Le um arquivo POSIX .tar de partidas JSON da API da Riot (100% Nim puro)
## e grava um cache binario compacto deduplicado por match_id para treino rapido.
##
## Formato binario (magic "TFTCS1\0\0"):
##   magic: 8 bytes
##   numFeatures: int32
##   numMatches: int32
##   puladas: int32
##   para cada feature: len:int32 + bytes
##   para cada match (8 tabuleiros por match, ranked queue_id=1100):
##     matchIdLen:int32 + matchIdBytes
##     para b in 0..7:
##       placement:int32, nivel:int32, somaEstrelas:int32, totalItens:int32
##       nFeats:int32, idx[nFeats]:int32, val[nFeats]:float32

import std/[json, os, sets, streams, strformat, strutils, tables, times]

proc campo(p: JsonNode, nome: string): JsonNode {.inline.} =
  if p.kind == JObject and p.hasKey(nome) and p[nome].kind != JNull:
    p[nome]
  else:
    newJArray()

proc parseOctal(buf: openArray[char], startIdx, length: int): int64 =
  var s = ""
  for i in startIdx..<(startIdx + length):
    let c = buf[i]
    if c == '\0' or c == ' ':
      if s.len > 0: break
      continue
    s.add(c)
  if s.len == 0: return 0
  for c in s:
    if c >= '0' and c <= '7':
      result = result * 8 + int64(ord(c) - ord('0'))
    else:
      break

proc extrairChars(p: JsonNode,
                  vocabMap: var Table[string, int32],
                  vocabList: var seq[string],
                  outIdx: var seq[int32],
                  outVal: var seq[float32]): tuple[placement, nivel, somaEstrelas, totalItens: int32] =
  template intern(nome: string): int32 =
    if vocabMap.hasKey(nome):
      vocabMap[nome]
    else:
      let id = int32(vocabList.len)
      vocabList.add(nome)
      vocabMap[nome] = id
      id

  outIdx.setLen(0)
  outVal.setLen(0)

  result.placement = int32(p.campo("placement").getInt())
  let nivel = p.campo("level").getInt()
  result.nivel = int32(nivel)
  outIdx.add(intern("L:" & $nivel))
  outVal.add(1.0'f32)

  var contagemItens = initTable[string, int]()
  var nUnidades, somaEstrelas, totalItens, carries = 0
  for u in p.campo("units"):
    let id = u.campo("character_id").getStr()
    if id.len == 0: continue
    let estrela = clamp(u.campo("tier").getInt(), 1, 3)
    inc nUnidades
    somaEstrelas += estrela
    outIdx.add(intern("U:" & id & ":" & $estrela))
    outVal.add(1.0'f32)
    var itensNaUnidade = 0
    for item in u.campo("itemNames"):
      let nome = item.getStr()
      if nome.len == 0: continue
      contagemItens[nome] = contagemItens.getOrDefault(nome, 0) + 1
      inc totalItens
      inc itensNaUnidade
    if itensNaUnidade >= 3: inc carries
  for nome, n in contagemItens:
    outIdx.add(intern("I:" & nome))
    outVal.add(n.float32)

  result.somaEstrelas = int32(somaEstrelas)
  result.totalItens = int32(totalItens)

  for tr in p.campo("traits"):
    let nome = tr.campo("name").getStr()
    if nome.len == 0: continue
    let numUnidades = tr.campo("num_units").getInt()
    let tier = tr.campo("tier_current").getInt()
    if numUnidades > 0:
      outIdx.add(intern("TQ:" & nome))
      outVal.add(min(numUnidades.float32 / 6.0'f32, 1.0'f32))
    if tier > 0:
      outIdx.add(intern("T:" & nome & ":" & $tier))
      outVal.add(1.0'f32)

  let augments = p.campo("augments")
  if augments.kind == JArray:
    for a in augments:
      let nome = a.getStr()
      if nome.len > 0:
        outIdx.add(intern("A:" & nome))
        outVal.add(1.0'f32)

  outIdx.add(intern("N:unidades")); outVal.add(nUnidades.float32 / 10.0'f32)
  outIdx.add(intern("N:estrelas")); outVal.add(somaEstrelas.float32 / 24.0'f32)
  outIdx.add(intern("N:itens"));    outVal.add(totalItens.float32 / 18.0'f32)
  outIdx.add(intern("N:carry3"));   outVal.add(carries.float32 / 3.0'f32)
  outIdx.add(intern("N:nivel"));    outVal.add(nivel.float32 / 10.0'f32)

type
  BoardRec = object
    placement, nivel, somaEstrelas, totalItens: int32
    idx: seq[int32]
    val: seq[float32]

  MatchRec = object
    matchId: string
    boards: array[8, BoardRec]

proc main() =
  if paramCount() < 2:
    quit("Uso: tar_para_cache <entrada.tar> <saida.bin>")
  let tarPath = paramStr(1)
  let outPath = paramStr(2)
  let t0 = epochTime()

  var fs = newFileStream(tarPath, fmRead)
  if fs == nil:
    quit("Erro ao abrir: " & tarPath)
  defer: fs.close()

  var vocabMap = initTable[string, int32]()
  var vocabList: seq[string] = @[]
  var seenMatches = initHashSet[string]()
  var matches: seq[MatchRec] = @[]
  var puladas = 0'i32
  var lidas = 0
  var duplicadas = 0

  var header: array[512, char]
  var payloadBuf = ""
  var longName = ""

  while true:
    let got = fs.readData(addr header[0], 512)
    if got < 512:
      break
    var allZero = true
    for i in 0..<512:
      if header[i] != '\0':
        allZero = false
        break
    if allZero:
      break

    var name = ""
    if longName.len > 0:
      name = longName
      longName = ""
    else:
      for i in 0..<100:
        if header[i] == '\0': break
        name.add(header[i])

    let typeFlag = header[156]
    let size = parseOctal(header, 124, 12)
    let pad = (512 - (size mod 512)) mod 512

    if typeFlag == 'L':
      # GNU LongLink filename
      longName = newString(size)
      if size > 0:
        discard fs.readData(addr longName[0], int(size))
      longName = longName.strip(chars = {'\0'})
      if pad > 0:
        var dummy: array[512, char]
        discard fs.readData(addr dummy[0], int(pad))
      continue

    if typeFlag != '0' and typeFlag != '\0':
      # Pula diretorios, cabecalhos PAX ('x', 'g'), etc.
      if size + pad > 0:
        fs.setPosition(fs.getPosition() + size + pad)
      continue

    if not name.endsWith(".json") or size <= 0 or size > 2_000_000:
      if size + pad > 0:
        fs.setPosition(fs.getPosition() + size + pad)
      continue

    payloadBuf.setLen(int(size))
    let readBytes = fs.readData(addr payloadBuf[0], int(size))
    if pad > 0:
      var dummy: array[512, char]
      discard fs.readData(addr dummy[0], int(pad))
    if readBytes < int(size):
      break

    inc lidas
    var embrulho: JsonNode
    try:
      embrulho = parseJson(payloadBuf)
    except CatchableError:
      inc puladas
      continue

    let matchId = embrulho.campo("match_id").getStr()
    if matchId.len == 0:
      inc puladas
      continue
    if matchId in seenMatches:
      inc duplicadas
      continue

    let info = embrulho.campo("dados").campo("info")
    if info.campo("queue_id").getInt() != 1100:
      inc puladas
      continue
    let participantes = info.campo("participants")
    if participantes.kind != JArray or participantes.len != 8:
      inc puladas
      continue

    seenMatches.incl(matchId)
    var mRec = MatchRec(matchId: matchId)
    var ok = true
    for bi in 0..7:
      let p = participantes[bi]
      var bRec: BoardRec
      let meta = extrairChars(p, vocabMap, vocabList, bRec.idx, bRec.val)
      if meta.placement < 1 or meta.placement > 8:
        ok = false
        break
      bRec.placement = meta.placement
      bRec.nivel = meta.nivel
      bRec.somaEstrelas = meta.somaEstrelas
      bRec.totalItens = meta.totalItens
      mRec.boards[bi] = bRec
    if ok:
      matches.add(mRec)
      if matches.len mod 20_000 == 0:
        echo &"  ... {matches.len} partidas ranked extraidas ({epochTime() - t0:.1f}s)"
    else:
      inc puladas

  # Grava cache binario compacto
  createDir(parentDir(outPath))
  var outS = newFileStream(outPath, fmWrite)
  if outS == nil:
    quit("Erro ao criar: " & outPath)
  defer: outS.close()

  let magic = "TFTCS1\0\0"
  outS.writeData(unsafeAddr magic[0], 8)
  var nFeat = int32(vocabList.len)
  var nMatch = int32(matches.len)
  outS.write(nFeat)
  outS.write(nMatch)
  outS.write(puladas)
  for s in vocabList:
    var sl = int32(s.len)
    outS.write(sl)
    if sl > 0: outS.writeData(unsafeAddr s[0], int(sl))
  for m in matches:
    var ml = int32(m.matchId.len)
    outS.write(ml)
    if ml > 0: outS.writeData(unsafeAddr m.matchId[0], int(ml))
    for bi in 0..7:
      let b = m.boards[bi]
      outS.write(b.placement)
      outS.write(b.nivel)
      outS.write(b.somaEstrelas)
      outS.write(b.totalItens)
      var fl = int32(b.idx.len)
      outS.write(fl)
      if fl > 0:
        outS.writeData(unsafeAddr b.idx[0], int(fl) * 4)
        outS.writeData(unsafeAddr b.val[0], int(fl) * 4)

  let dt = epochTime() - t0
  echo &"Concluido em {dt:.1f}s: lidas={lidas}, ranked_unicas={matches.len}, duplicadas={duplicadas}, puladas={puladas}"
  echo &"Vocabulario={vocabList.len} features | Cache={outPath} ({getFileSize(outPath) div (1024*1024)} MB)"

main()
