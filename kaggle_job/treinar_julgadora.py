# Treino da Julgadora Ternaria de TFT (GPU Kaggle)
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
