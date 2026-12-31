# IA ternária para TFT — como treinar sem professor

Estudo de 2026-12-30. Pedido refinado conferido no corretor-cego: 86/100, 0 graves.

## O ponto principal

Não precisamos de um professor tipo Stockfish. No TFT, o professor é o
resultado real da partida: cada partida da API oficial traz 8 tabuleiros
finais e a colocação de cada um (1º a 8º). A rede aprende comparando os
tabuleiros do mesmo lobby: quem ficou na frente tinha o tabuleiro mais
forte. São 28 comparações por partida, de graça, sem ninguém rotular.

## O que a API dá e o que ela não dá

Dá (tft-match-v1): unidades finais com estrela e itens, sinergias ativas,
augments, nível, colocação, rodada da eliminação e ouro restante.
Não dá: loja de cada rodada, ouro rodada a rodada, decisões de reroll e
de subir de nível, posicionamento no tabuleiro. Ou seja: a API ensina
"que tabuleiro é forte", mas não ensina diretamente "o que clicar agora".
A decisão vem depois, por busca: testar tabuleiros candidatos na rede
julgadora e recomendar o melhor caminho, igual ao xadrez testa lances.

Campos que vazam o resultado e ficam fora da entrada: ouro restante,
rodada da eliminação, jogadores eliminados e dano total. Se entrarem, a
rede decora o placar em vez de aprender força de tabuleiro.

## A chave e os limites (foto de 2026-12-30)

- A chave atual está EXPIRADA desde 14/12/2026. Precisa clicar em
  REGENERATE API KEY; aí começa uma janela nova de 24h.
- Limites mostrados no portal: 20 pedidos por segundo e 100 pedidos a
  cada 2 minutos, por região (routing value).
- Conta prática: 100 a cada 2 min = 3.000 pedidos por hora. Quase tudo
  vai para baixar partidas (1 pedido = 1 partida = 8 tabuleiros), então
  dá cerca de 2.900 partidas por hora, umas 23 mil tabuleiros por hora.
  Em 4 horas de coleta: mais de 10 mil partidas, 80 mil tabuleiros.
- A lista de jogadores Challenger e a lista de partidas de cada jogador
  custam poucos pedidos; o gargalo é baixar partida por partida.

## As três fases do treino

### Fase 1 — Julgadora (a que a API ensina)
- Entrada: unidades + estrelas + itens + sinergias + augments + nível.
- Saída: força do tabuleiro, chance de top 4 e colocação esperada.
- Treino: comparar pares do mesmo lobby (quem ficou na frente) + prever
  top 4. Rede nasce ternária (QAT), tamanhos 512/1024/2048 para comparar,
  igual à escada do xadrez.
- Prova definida antes: no teste separado, acertar pelo menos 62% das
  comparações do mesmo lobby, AUC de top 4 de pelo menos 0,70, e ficar a
  no máximo 2 pontos da rede float do mesmo tamanho. Pesos até 256 KB e
  julgamento em menos de 5 ms na CPU, para morar no overlay.

### Fase 2 — Recomendação por busca (sem treinar decisão)
- Com a julgadora pronta, o overlay testa candidatos: comprar cada carta
  da loja, trocar uma unidade, segurar ouro, subir de nível, reroll.
- As regras de economia são conhecidas e exatas (juros, sequência,
  chances da loja por nível, tamanho do pool), então a conta de "vale a
  pena rerollar?" é matemática + força estimada pela rede, sem precisar
  de professor de decisão.

### Fase 3 — Auto-jogo em simulador simplificado (o professor vira o jogo)
- Simulador em Nim só da parte de fora do combate: loja, pool, ouro,
  nível, augments sorteados. O combate não é simulado golpe a golpe: a
  julgadora da fase 1 estima quem ganha, que é o mesmo truque que a
  própria Riot contou usar para treinar agentes de TFT.
- 8 cópias da IA jogam lobbies entre si; a recompensa é a colocação.
  Ela aprende economia e transição jogando contra si mesma, e só sobe
  para o overlay se provar melhor que a versão anterior.

## Cuidados

- Patch muda o jogo: dataset e pesos são versionados por set/patch e a
  coleta se repete a cada patch grande. Tabuleiro de patch velho ensina
  meta velho.
- Separar treino e teste por partida e por tempo; a mesma partida nunca
  aparece dos dois lados.
- Chave nunca por chat nem no Git: entrada segura, uso local, e a chave
  regenerada vale 24h — coletar primeiro, treinar depois, porque o
  dataset fica e a chave expira.
- Coach no overlay, sem automatizar clique: a decisão de jogar pela
  conta continua aberta e separada deste estudo.

## Próxima fatia (quando aprovar)

1. Ele regenera a chave no portal (botão na foto) e entrega pelo caminho
   seguro, sem colar no chat.
2. Coletor em Nim: Challenger BR → partidas recentes → baixar partidas
   respeitando 100 pedidos a cada 2 minutos, salvando tudo em disco com
   retomada se cair.
3. Treino da julgadora ternária 512/1024/2048 contra float, com a prova
   acima, e relatório em linguagem leiga.

## Adendo de 2026-12-30 (noite): não nivelar por baixo, sites e Kaggle

- O perigo apontado pelo usuário é real: imitar a média ensina a média.
  Defesas no desenho: sementes só de Challenger/Grão-Mestre/Mestre (o
  coletor já nasce assim e marca o elo de origem de cada partida);
  treino por comparação dentro do lobby, onde o 8º lugar é exemplo do
  que evitar, não modelo a imitar; peso maior para tabuleiro de quem
  ficou no topo; e a fase 3 de auto-jogo, que é o que permite passar
  do teto humano, porque a recompensa é ganhar, não copiar.
- Sites de meta (TFTAcademy e outros) entram como conhecimento prévio,
  não como verdade: as comps e tiers que o overlay já sincroniza viram
  característica de entrada ("este tabuleiro parece com a comp S tal")
  e ponto de partida da busca. Quem decide o peso disso é o resultado
  real das partidas. Uso respeitando os termos de cada site, como já é
  feito no sync atual do overlay.
- Kaggle: para a fase 1 não precisa. O dataset é tabela pequena
  (dezenas de milhares de tabuleiros) e a rede ternária treina rápido
  em CPU/Daytona e na RX 6600. Kaggle vira interessante na fase 3, se o
  auto-jogo pedir milhões de lobbies simulados, ou para varrer muitos
  tamanhos de rede em paralelo. A coleta fica aqui: chave de 24h não
  vai para notebook de terceiro.
- Coletor em Nim pronto e testado contra servidor falso no formato da
  Riot: baixou, retomou sem repetir partida e respeita margem abaixo
  do limite (90 pedidos a cada 2 min por região, contra 100 oficiais).
- Correções do usuário em 2026-12-30 à noite: sem rede float de comparação (só a escada ternária entre si e contra regra simples) e sem limite de tamanho de pesos (tamanho vira só informação no relatório; degrau maior entra na escada se o conhecimento seguir subindo).
- Pergunta do usuário em 2026-12-30 21:28: a IA vai só valer até a próxima atualização ou, recebendo o patch, diz o que fica forte/fraco? Desenho: julgadora com características de atributos (custo, vida, dano, números da habilidade, breakpoints) além da identidade, para o patch entrar como mudança de atributo e a rede rejulgar os tabuleiros; prova por backtest (treinar antes do patch, prever ranking de comps depois, comparar com o real). Limite honesto: mecânica nova sem precedente e adaptação do meta ela não adivinha; ela estima força, o farm pós-patch corrige.
