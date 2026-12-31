## Conector Kaggle em Nim puro (zero dependencias externas).
## Le credenciais de ~/.kaggle/kaggle.json sem gravar nem exibir a chave.

import std/[os, osproc, json, parseopt, strutils, base64, streams]

const
  KaggleBase = "https://www.kaggle.com/api/v1"
  CurlBin = when defined(windows): "curl.exe" else: "curl"

  DefaultKernelTemplate = """# Treino da Julgadora Ternaria de TFT (GPU Kaggle)
# Escada de larguras: 512, 1024, 2048, 4096, 8192
import glob
import json
import os
import time
import numpy as np
import torch
import torch.nn as nn
from torch.utils.data import TensorDataset, DataLoader

DEVICE = "cuda" if torch.cuda.is_available() else "cpu"
OUT_DIR = "/kaggle/working/pesos"
os.makedirs(OUT_DIR, exist_ok=True)


class TernarizeSTE(torch.autograd.Function):
    @staticmethod
    def forward(ctx, w):
        scale = w.abs().mean().clamp(min=1e-6)
        thresh = 0.7 * scale
        q = torch.where(w > thresh, 1.0, torch.where(w < -thresh, -1.0, 0.0))
        return q * scale

    @staticmethod
    def backward(ctx, grad_output):
        return grad_output


class TernaryLinear(nn.Module):
    def __init__(self, in_features, out_features):
        super().__init__()
        self.weight = nn.Parameter(torch.empty(out_features, in_features))
        self.bias = nn.Parameter(torch.zeros(out_features))
        nn.init.kaiming_uniform_(self.weight, a=np.sqrt(5))

    def forward(self, x):
        qw = TernarizeSTE.apply(self.weight)
        return nn.functional.linear(x, qw, self.bias)


class JulgadoraTernaria(nn.Module):
    def __init__(self, in_dim, hidden):
        super().__init__()
        self.net = nn.Sequential(
            TernaryLinear(in_dim, hidden),
            nn.ReLU(),
            TernaryLinear(hidden, max(hidden // 2, 64)),
            nn.ReLU(),
            nn.Linear(max(hidden // 2, 64), 1),
        )

    def forward(self, x):
        return self.net(x).squeeze(-1)


def carregar_partidas_json():
    paths = glob.glob("/kaggle/input/**/*.json", recursive=True)
    xs, ys = [], []
    vocab_units, vocab_traits = {}, {}
    for p in paths:
        try:
            with open(p, "r", encoding="utf-8") as f:
                data = json.load(f)
            participants = data.get("dados", {}).get("info", {}).get("participants", [])
            if len(participants) != 8:
                continue
            for part in participants:
                pl = float(part.get("placement", 0))
                if not (1.0 <= pl <= 8.0):
                    continue
                row = {"level": float(part.get("level", 1)), "gold": float(part.get("gold_left", 0)),
                       "units": [], "traits": []}
                for u in part.get("units", []):
                    cid = u.get("character_id", "")
                    if cid not in vocab_units:
                        vocab_units[cid] = len(vocab_units)
                    row["units"].append((vocab_units[cid], float(u.get("tier", 1)),
                                         float(u.get("rarity", 0)) + 1.0, float(len(u.get("itemNames", [])))))
                for t in part.get("traits", []):
                    tn = t.get("name", "")
                    if tn not in vocab_traits:
                        vocab_traits[tn] = len(vocab_traits)
                    row["traits"].append((vocab_traits[tn], float(t.get("tier_current", 0))))
                xs.append(row)
                ys.append(pl)
        except Exception:
            continue

    if len(xs) < 64:
        print(f"Poucos dados reais em /kaggle/input ({len(xs)} amostras). Gerando lote sintetico de validacao.")
        rng = np.random.default_rng(42)
        in_dim = 128
        X = rng.normal(size=(8192, in_dim)).astype(np.float32)
        w_true = rng.normal(size=(in_dim,)).astype(np.float32)
        score = X @ w_true + 0.1 * rng.normal(size=(8192,)).astype(np.float32)
        # Mapeia score para colocacao 1..8
        ranks = np.argsort(np.argsort(-score))
        y = (1.0 + 7.0 * (ranks / max(len(ranks) - 1, 1))).astype(np.float32)
        return X, y, {"origem": "sintetico", "in_dim": in_dim, "amostras": len(y)}

    max_u = max(len(vocab_units), 1)
    max_t = max(len(vocab_traits), 1)
    in_dim = 2 + max_u + max_t
    X = np.zeros((len(xs), in_dim), dtype=np.float32)
    for i, r in enumerate(xs):
        X[i, 0] = r["level"] / 10.0
        X[i, 1] = min(r["gold"], 100.0) / 100.0
        for uid, tier, cost, items in r["units"]:
            X[i, 2 + uid] += cost * (1.0 + 0.6 * (tier - 1.0)) * (1.0 + 0.1 * items)
        for tid, tc in r["traits"]:
            X[i, 2 + max_u + tid] = tc
    y = np.array(ys, dtype=np.float32)
    return X, y, {"origem": "real", "in_dim": in_dim, "amostras": len(y), "partidas": len(y) // 8}


def salvar_pesos_ternarios(model, path):
    payload = {}
    for k, v in model.state_dict().items():
        arr = v.detach().cpu().numpy()
        if "weight" in k and arr.ndim == 2:
            scale = max(float(np.abs(arr).mean()), 1e-6)
            thresh = 0.7 * scale
            q = np.where(arr > thresh, 1, np.where(arr < -thresh, -1, 0)).astype(np.int8)
            payload[k + "_q"] = q
            payload[k + "_scale"] = np.array([scale], dtype=np.float32)
        else:
            payload[k] = arr.astype(np.float32)
    np.savez_compressed(path, **payload)


def main():
    print("Device:", DEVICE)
    X, y, info = carregar_partidas_json()
    print("Dataset:", info)

    n = len(y)
    idx = np.random.default_rng(123).permutation(n)
    split = int(n * 0.85)
    tr_idx, va_idx = idx[:split], idx[split:]

    tr_ds = TensorDataset(torch.from_numpy(X[tr_idx]), torch.from_numpy(y[tr_idx]))
    va_x = torch.from_numpy(X[va_idx]).to(DEVICE)
    va_y = torch.from_numpy(y[va_idx]).to(DEVICE)
    tr_loader = DataLoader(tr_ds, batch_size=256, shuffle=True)

    larguras = [512, 1024, 2048, 4096, 8192]
    resultados = []
    for h in larguras:
        t0 = time.time()
        model = JulgadoraTernaria(info["in_dim"], h).to(DEVICE)
        opt = torch.optim.AdamW(model.parameters(), lr=1e-3)
        loss_fn = nn.MSELoss()
        for epoch in range(8):
            model.train()
            for bx, by in tr_loader:
                bx, by = bx.to(DEVICE), by.to(DEVICE)
                opt.zero_grad()
                loss = loss_fn(model(bx), by)
                loss.backward()
                opt.step()
        model.eval()
        with torch.no_grad():
            pred = model(va_x)
            mae = float((pred - va_y).abs().mean().item())
            rmse = float(torch.sqrt(loss_fn(pred, va_y)).item())
        dt = time.time() - t0
        out_file = os.path.join(OUT_DIR, f"julgadora_h{h}.npz")
        salvar_pesos_ternarios(model, out_file)
        row = {"hidden": h, "mae": round(mae, 4), "rmse": round(rmse, 4),
               "tempo_s": round(dt, 2), "bytes": os.path.getsize(out_file)}
        print("Degrau:", row)
        resultados.append(row)

    with open(os.path.join(OUT_DIR, "metricas.json"), "w", encoding="utf-8") as f:
        json.dump({"device": DEVICE, "dataset": info, "resultados": resultados}, f, indent=2)
    print("Concluido. Arquivos em", OUT_DIR)


if __name__ == "__main__":
    main()
"""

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

proc cmdPreparar(creds: KaggleCreds, jobDir, slug: string, forcar: bool) =
  createDir(jobDir)
  let metaPath = jobDir / "kernel-metadata.json"
  let scriptPath = jobDir / "treinar_julgadora.py"

  if forcar or not fileExists(metaPath):
    let meta = %*{
      "id": creds.username & "/" & slug,
      "title": "TFT Julgadora Ternaria",
      "code_file": "treinar_julgadora.py",
      "language": "python",
      "kernel_type": "script",
      "is_private": true,
      "enable_gpu": true,
      "enable_tpu": false,
      "enable_internet": true,
      "dataset_sources": [],
      "competition_sources": [],
      "kernel_sources": []
    }
    writeFile(metaPath, meta.pretty() & "\n")
    echo "Gerado: ", metaPath
  else:
    echo "Mantido (ja existe): ", metaPath

  if forcar or not fileExists(scriptPath):
    writeFile(scriptPath, DefaultKernelTemplate)
    echo "Gerado: ", scriptPath
  else:
    echo "Mantido (ja existe): ", scriptPath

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
  let scriptPath = jobDir / "treinar_julgadora.py"
  if not fileExists(metaPath) or not fileExists(scriptPath):
    stderr.writeLine "Erro: execute --cmd:preparar antes de --cmd:push."
    quit(2)
  let meta = parseJson(readFile(metaPath))
  let codeText = readFile(scriptPath)
  let idVal = meta.getOrDefault("id").getStr(creds.username & "/" & slug)

  let payload = %*{
    "slug": idVal,
    "newTitle": meta.getOrDefault("title").getStr("TFT Julgadora Ternaria"),
    "text": codeText,
    "language": meta.getOrDefault("language").getStr("python"),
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
  echo "Uso: kaggle_runner --cmd:<listar|preparar|push|status|baixar> [--slug:tft-julgadora-ternaria] [--dir:kaggle_job] [--saida:pesos] [--forcar]"

proc main() =
  var cmd = "listar"
  var slug = "tft-julgadora-ternaria"
  var jobDir = "kaggle_job"
  var saidaDir = "pesos"
  var forcar = false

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
      of "forcar", "f": forcar = true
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
  of "preparar": cmdPreparar(creds, jobDir, slug, forcar)
  of "push": cmdPush(creds, jobDir, slug)
  of "status": cmdStatus(creds, slug)
  of "baixar": cmdBaixar(creds, slug, saidaDir)
  else:
    stderr.writeLine "Comando desconhecido: " & cmd
    printUsage()
    quit(2)

main()
