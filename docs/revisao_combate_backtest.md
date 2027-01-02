# Revisão independente: simulador TFT mecânico e backtest

Base: `10c504904ff2eeca92f76714d741afa118a8609a`.
Head auditado: `069b06014d5341c5e8b1e81609379ba9e1eafae0`.
Nim 2.4.4 Linux amd64. Apenas CPU offline, código público e fixtures
sintéticas. Nenhum modelo/peso, dataset, API Riot, treino, partida online
ou coleta foi executado. Não testamos força real nem fidelidade TFT.

## Defeitos reproduzidos e correções estreitas

**Iniciativa fixa.** Alternar a ordem a cada tick não é simetria:
a cadência de ataque faz certos campeões agirem sempre em ticks pares ou
ímpares. Em 94 tabuleiros espelhados de uma unidade ×128 seeds, no head
A venceu 6.002 de 12.032 (49,88% agregado), mas vários campeões tiveram
0/128 ou 128/128, escondidos pelo agregado.

A correção escolhe a fase inicial pelo RNG fornecido, uma vez por combate
não vazio, e mantém alternância. Dada a mesma seed, resultado e RNG final
repetem; trocar lado e fase inicial em pares de seeds espelhados reproduziu
3.008/3.008 resultados complementares (94 pares ×32 seeds), com mesma
duração, sobreviventes e RNG final, nesses casos não empatados.

No espelho idêntico, após correção, A=6.041/12.032 (50,21% agregado);
93/94 campeões ficam entre 53 e 72 vitórias de 128. A exceção ID87
venceu 128/128 para A, **todos a 45s**. A fixture prova igualdade de
sobreviventes e fração de HP no timeout para uma seed: a regra anterior
`>=` favorece A. Não mudamos essa regra nesta rodada; não há simetria
perfeita em empates.

**Ordem arbitrária de itens.** Warmog + Bloodthirster em uma mesma
unidade: HP final 1.300 em ambas ordens, mas shield 260 vs 140 no head.
Ordenamos os até três IDs de itens e calculamos shields percentuais
iniciais sobre HP final dos itens, antes de sinergia de HP. Resultado
260/260. Seis permutações de três itens verificaram o objeto CombatUnit
igual e porcentagem de shield sobre HP final. Não é tentativa de
reproduzir com exatidão as mecânicas de item do TFT.

**Empates do preditor.** O backtest tratava `sA > sB` falso como
predição B mesmo quando os scores eram iguais; alterar a ordem dos
oito slots em fixture com scores iguais dava 0%/100% de acerto, MAE
0/4, embora AUC fosse 0,5. A correção dá 0,5 de crédito por par
indeterminado e reporta o número de empates; MAE é a expectativa do
erro absoluto uniforme sobre as posições empatadas (não simplesmente
erro do rank médio). AUC já usava rank médio e não mudou. Fixture
0,5/0,5 de acerto, MAE 2,625/2,625, AUC 0,5/0,5; empate parcial
também invariável sob permutação conjunta de dados e scores.

**ID vazio/inválido.** Cache sintético do backtest admitia uma partida
sem ID como inédita, impossibilitando deduplicação confiável. A correção
rejeita ID vazio ou com espaços marginais e registra o contador separado;
se cache antigo contém tal ID, falha explicitamente em vez de declarar
novidade. O fixture com IDs válidos, duplicados, antigos e inválidos
aceita exatamente um novo ID válido, descarta dois overlaps e três
inválidos; cache antigo inválido falha.

## Testes e limites

- Suítes existentes, filtradas para **não carregar pesos**, release:
  baseline 10 simulador +3 loja; head 11+3; candidato 11+3.
  Os testes de pesos e arena neural real foram deliberadamente omitidos.
- A saída JSON de oito simulações legadas (juiz de regra fixa,
  `simulateMatch`) é byte a byte igual baseline/head/candidato,
  SHA-256 local `5bdac2ed72d4c9ad93d574b182d2aa86b76882758513b416745f1f6d2234e71d`.
- Novas suites Nim debug e release: 5 regressões de combate, 3 de
  backtest, 1 de entrada pública da arena — 9/9 por perfil, 18 total.
- O teste público roda 8 seeds do `simulateArenaMatch(cmMechanical)`
  com juízes de regra fixa; repetição determinística, colocações únicas
  1..8, recompensa/nível coerentes, rounds ≤60; caminho
  `cmJudgeSigmoid` igual ao wrapper legado.
- 94 unidades ×3 níveis de estrela ×44 IDs de item (triplicados para
  stress) construíram equipe com HP positivo, HP/AD/AS/mana/shield
  finitos. IDs fora do catálogo são ignorados e 13 unidades truncadas
  a 12 (cap de implementação, não ocupação real TFT).
- `arena_combate` e `backtest_cego` compilaram no head e no candidato;
  não foram executados em caches/pesos reais.

## Reproduzir em cópia local do código (sem pesos)

Nim 2.4.4, do diretório raiz:

```sh
nim c -r --path:src tests/test_combat_invariants.nim
nim c -r -d:backtestTestInclude tests/test_backtest_gates.nim
nim c -r tests/test_arena_synthetic.nim
nim c -r -d:release --path:src tests/test_combat_invariants.nim
nim c -r -d:release -d:backtestTestInclude tests/test_backtest_gates.nim
nim c -r -d:release tests/test_arena_synthetic.nim
```

Nas suítes existentes, compilar sem `-r`, executar o binário de
`test_simulador` com os filtros:
`'Juros:*' 'Probabilidades da loja*' 'Pool:*' 'Estrelas:*'
'Julgadora: componente*' 'Eliminacao*' 'Determinismo:*'
'Frequencia da loja*' 'Formato JSON*' 'MBVM-DB:*'
'Combate mecanico independente*'` e `test_shop_planning` sem filtro.
Usar diretório temporário; MBVM escreve sua própria fixture local.

## Defeitos/limitações não alterados nesta rodada

- AS=5 em 1s de ticks de 0,25s executa 4 ataques, acumula 1 pendente;
  a regra de cadência acima de 4 AS precisa de especificação/teste à parte.
- Dois tabuleiros vazios retornam vencedor sorteado e sobrevivente 1
  fictício; timeout exato favorece A. Empate/dano/economia precisam
  desenho conjunto do simulador. Sem alteração aqui.
- Board só tem lista de unidades, sem coordenadas/ocupação de hexágonos;
  ataque e alvo podem depender de ordem da lista quando há empate.
  Skills são aproximação genérica por custo, traits/itens são heurísticas.
  Não se pode inferir fidelidade real sem logs de combate representativos.
- Arena reconstrói items do vetor agregado, não conhece portadores reais;
  usa colocação final de lobby, não resultado de combate real 1×1.
  Métrica de empate em `arena_combate --diag` permanece independente e
  não foi alterada nesta correção do backtest.
- Cache do backtest não tem timestamp nem manifesto por modelo; overlap
  zero com **um** cache antigo não prova separação temporal nem ausência
  nos outros corpora de treino. A arena lê IDs de partidas mas divide
  linhas/lobbies sem dedup explícito por partida; se cache contiver
  duplicatas, split treino/teste pode vazar. Não verificamos dados reais.
  O P:* ainda precisa de contrato de atributos/chaves de patch por modelo
  e paridade treino/inferência. A validação futura deve exigir manifesto
  de IDs e hash do dataset para cada modelo, timestamp/corte de treino,
  dedup entre todos os splits por ID, política de empate e métricas
  agrupadas por lobby com incerteza. Fixar protocolo antes de comparar.
