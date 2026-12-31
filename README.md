# Simulador Offline de TFT (Nim puro)

Fase 3 da IA ternária de Teamfight Tactics: simulador offline determinístico de partidas completas de 8 jogadores, com julgadora de força de tabuleiro plugável (`JudgeFn`).

## Requisitos
- Nim 2.2+ (testado em Nim 2.4.2, `--mm:orc`, zero dependências externas)

## Estrutura
- `simulador_tft.nim` — CLI (`--partidas`, `--semente`, `--saida`, `--detalhes`)
- `src/tft_rng.nim` — PRNG determinístico de 64 bits (`SplitMix64` + `Xoshiro256**`)
- `src/tft_types.nim` — tabelas oficiais (`PoolByCost`, `ShopOdds`, `XpToNextLevel`) e tipos
- `src/tft_judge.nim` — interface `JudgeFn*` e implementação inicial `forcaRegraFixa`
- `src/tft_engine.nim` — economia, loja, pool compartilhado, fusão de estrelas, combate e eliminação
- `src/tft_export.nim` — exportação JSON no formato do dataset real da API da Riot (≤ 20 KB/partida)
- `tests/test_simulador.nim` — suíte `unittest` das regras, determinismo, frequência da loja e exportação
- `pesos/` — diretório reservado para os pesos treinados da julgadora ternária

## Compilar
```powershell
nim c -d:release --mm:orc -o:simulador_tft.exe simulador_tft.nim
```

## Testar
```powershell
nim c -r -d:release --mm:orc tests/test_simulador.nim
```

## Executar / Benchmark
```powershell
.\simulador_tft.exe --partidas:10000 --semente:123456789
.\simulador_tft.exe --partidas:1 --semente:42 --saida:trabalho\amostra --detalhes
```

### Resultado de referência (Windows, 1 thread)
- 10.000/10.000 partidas com colocações únicas de 1 a 8
- Tempo: `15.132 ms` (**39.651 partidas/min**)
- Tamanho do JSON de amostra: `15.564 bytes`

## Status dos pesos
Ainda não há pesos treinados neste repositório; a versão atual usa `forcaRegraFixa` em `src/tft_judge.nim`.

## Conector Kaggle em Nim (`kaggle_runner.nim`)
Lê as credenciais locais de `~/.kaggle/kaggle.json` (sem gravar nem exibir a chave).

```powershell
# Compilar
nim c -d:release --mm:orc -o:kaggle_runner.exe kaggle_runner.nim

# Listar kernels da conta
.\kaggle_runner.exe --cmd:listar

# Gerar kaggle_job/ (kernel-metadata.json + treinar_julgadora.py)
.\kaggle_runner.exe --cmd:preparar

# Enviar para rodar na GPU do Kaggle
.\kaggle_runner.exe --cmd:push

# Consultar status
.\kaggle_runner.exe --cmd:status

# Baixar pesos gerados para pesos/
.\kaggle_runner.exe --cmd:baixar
```

## Armazenamento nativo em `mbvm-db` (`.mbvm8k2`)
O simulador inclui o codec binário `mbvm8k2` + grafo CSR em `src/mbvm/` e o adaptador `src/tft_mbvm_store.nim`:

```powershell
# Simula 100 partidas e grava em container unico .mbvm8k2 (1 no match -> 8 nos board via CSR)
.\simulador_tft.exe --partidas:100 --semente:42 --mbvm:trabalho\tft_100.mbvm8k2
```
