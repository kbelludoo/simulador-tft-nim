# Pesos da Julgadora Ternária

Este diretório está reservado para os arquivos de pesos treinados da rede ternária de avaliação de força de tabuleiro.

Atualmente, **não há pesos treinados** neste projeto: o simulador utiliza a julgadora inicial por regra fixa (`forcaRegraFixa`) definida em `src/tft_judge.nim`.

Quando o treino terminar, salve os pesos aqui (ex.: arquivos `.bin` / `.json` / `.safetensors` leves, ou via Git LFS se passarem de 100 MB) e conecte o carregador via interface `JudgeFn*` em `src/tft_judge.nim`.
