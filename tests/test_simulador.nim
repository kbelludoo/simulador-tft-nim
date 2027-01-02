## Suite de testes das regras do simulador offline de TFT.

import std/[unittest, json, os, tables]
import ../src/[tft_rng, tft_types, tft_judge, tft_ternary, tft_combat, tft_policy, tft_engine, tft_export, tft_mbvm_store]

proc placementsAreUnique(res: MatchResult): bool =
  var seen: array[1..NumPlayers, bool]
  for i in 0..<NumPlayers:
    let pl = res.players[i].placement
    if pl < 1 or pl > NumPlayers or seen[pl]:
      return false
    seen[pl] = true
  true

suite "Regras de TFT":
  test "Juros: 1 por 10 de ouro ate teto de 5":
    check calcInterest(-5) == 0
    check calcInterest(0) == 0
    check calcInterest(9) == 0
    check calcInterest(10) == 1
    check calcInterest(19) == 1
    check calcInterest(20) == 2
    check calcInterest(35) == 3
    check calcInterest(49) == 4
    check calcInterest(50) == 5
    check calcInterest(80) == 5
    check calcInterest(250) == 5

  test "Probabilidades da loja somam 100% em todos os niveis 1..10":
    for lv in 1..10:
      var sum = 0
      for cost in 1..5:
        check ShopOdds[lv][cost] >= 0
        sum += ShopOdds[lv][cost]
      check sum == 100

  test "Pool: 30 copias custo 1, 10 copias custo 5, esgotamento e devolucao":
    var pool = initPool()
    let c1 = CostRange[1][0]
    let c5 = CostRange[5][0]
    check pool.remaining[c1] == 30
    check pool.remaining[c5] == 10

    for i in 0..<30:
      check takeFromPool(pool, c1) == true
    check pool.remaining[c1] == 0
    check takeFromPool(pool, c1) == false

    for i in 0..<10:
      check takeFromPool(pool, c5) == true
    check pool.remaining[c5] == 0
    check takeFromPool(pool, c5) == false

    returnToPool(pool, c1, 3)
    check pool.remaining[c1] == 3
    returnToPool(pool, c5, 20) # respeita teto de 10
    check pool.remaining[c5] == 10

  test "Estrelas: juntar 3 copias funde 1->2 e 2->3":
    var pool = initPool()
    let uid = CostRange[1][0]
    var p = Player(id: 0, hp: 100, gold: 100, level: 5, alive: true)
    for s in 0..<ShopSize: p.shop[s] = -1

    # Compra 3 copias -> deve virar 1 unidade 2 estrelas
    for _ in 0..2:
      p.shop[0] = uid
      check buyUnit(p, pool, 0) == true
    check p.board.len + p.bench.len == 1
    let u2 = if p.board.len == 1: p.board[0] else: p.bench[0]
    check u2.star == 2
    check pool.remaining[uid] == 27

    # Compra mais 6 copias (total 9) -> deve virar 1 unidade 3 estrelas
    for _ in 0..5:
      p.shop[0] = uid
      check buyUnit(p, pool, 0) == true
    check p.board.len + p.bench.len == 1
    let u3 = if p.board.len == 1: p.board[0] else: p.bench[0]
    check u3.star == 3
    check pool.remaining[uid] == 21

  test "Julgadora: componente da bonus fixo de 10% por item":
    let uid = CostRange[1][0]
    let b0 = Board(units: @[UnitInstance(unitId: uid, star: 1, components: [-1, -1, -1], compCount: 0)], level: 1)
    let b1 = Board(units: @[UnitInstance(unitId: uid, star: 1, components: [0, -1, -1], compCount: 1)], level: 1)
    let b2 = Board(units: @[UnitInstance(unitId: uid, star: 1, components: [0, 1, -1], compCount: 2)], level: 1)
    let s0 = forcaRegraFixa(b0)
    let s1 = forcaRegraFixa(b1)
    let s2 = forcaRegraFixa(b2)
    check abs((s1 / s0) - 1.10) < 1e-9
    check abs((s2 / s0) - 1.20) < 1e-9

  test "Eliminacao ao zerar vida e colocacoes unicas 1..8":
    let res = simulateMatch(20261230'u64, 1, forcaRegraFixa)
    check placementsAreUnique(res)
    for i in 0..<NumPlayers:
      check res.players[i].reward == res.players[i].placement
      check res.players[i].level >= 1
      check res.players[i].level <= MaxLevel

  test "Determinismo: mesma semente -> mesmo resultado em 100/100 execucoes":
    let refJson = toDatasetJson(simulateMatch(987654321'u64, 7, forcaRegraFixa))
    for _ in 1..100:
      let curJson = toDatasetJson(simulateMatch(987654321'u64, 7, forcaRegraFixa))
      check curJson == refJson

  test "Frequencia da loja em 100.000 cartas < 1 pp da tabela oficial":
    const levelsToTest = [4, 6, 8, 9]
    const totalCards = 100_000
    const rollsNeeded = totalCards div ShopSize

    for lv in levelsToTest:
      var rng = initRng(uint64(lv) * 777777'u64)
      var pool = initPool()
      var freq: array[1..5, int]
      for _ in 0..<rollsNeeded:
        let shop = rollShop(pool, lv, rng)
        for slot in 0..<ShopSize:
          let uid = shop[slot]
          inc freq[UnitCatalog[uid].cost]

      for cost in 1..5:
        let observedPct = (freq[cost].float64 / totalCards.float64) * 100.0
        let expectedPct = ShopOdds[lv][cost].float64
        check abs(observedPct - expectedPct) < 1.0

  test "Formato JSON igual ao dataset real e tamanho <= 20 KB":
    let res = simulateMatch(42'u64, 1, forcaRegraFixa)
    let raw = toDatasetJson(res)
    check raw.len <= 20 * 1024
    let j = parseJson(raw)
    check j.hasKey("match_id")
    check j.hasKey("elo_semente")
    check j.hasKey("coletado_em")
    check j.hasKey("dados")
    check j["dados"]["metadata"]["participants"].len == 8
    let parts = j["dados"]["info"]["participants"]
    check parts.len == 8
    let p0 = parts[0]
    for field in ["gold_left", "last_round", "level", "placement", "players_eliminated",
                  "puuid", "total_damage_to_players", "units", "traits"]:
      check p0.hasKey(field)
    if p0["units"].len > 0:
      let u0 = p0["units"][0]
      for field in ["character_id", "itemNames", "name", "rarity", "tier"]:
        check u0.hasKey(field)
    if p0["traits"].len > 0:
      let t0 = p0["traits"][0]
      for field in ["name", "num_units", "style", "tier_current", "tier_total"]:
        check t0.hasKey(field)

  test "Julgadora ternaria 512: carregamento, determinismo e simulacao completa":
    ativarJulgadoraTernaria("pesos/pesos_ternario_512.bin")
    check gTernaryModel.entrada > 500
    check gTernaryModel.oculto == 512
    check gTernaryModel.w1.len == gTernaryModel.oculto * gTernaryModel.entrada
    check gTernaryModel.w2.len == 2 * gTernaryModel.oculto

    let b = Board(
      level: 8,
      units: @[
        UnitInstance(unitId: 0, star: 2, components: [0, 1, 2], compCount: 3),
        UnitInstance(unitId: 5, star: 2, components: [3, -1, -1], compCount: 1)
      ]
    )
    let v1 = forcaTernaria(b)
    let v2 = forcaTernaria(b)
    check v1 == v2

    let res = simulateMatch(777'u64, 1, forcaTernaria)
    check placementsAreUnique(res)

  test "Catalogo real: unidades e traits casam com vocabulario e alteram forca":
    ativarJulgadoraTernaria("pesos/pesos_ternario_512.bin")
    var matchedUnits = 0
    for u in 0..<NumUnits:
      if gTernaryModel.vocab.hasKey("U:" & UnitCatalog[u].characterId & ":1") or
         gTernaryModel.vocab.hasKey("U:" & UnitCatalog[u].characterId & ":2"):
        inc matchedUnits
    var matchedTraits = 0
    for t in 0..<NumTraits:
      if gTernaryModel.vocab.hasKey("TQ:" & TraitCatalog[t].name):
        inc matchedTraits
    check matchedUnits >= 80
    check matchedTraits >= 40

    # Dois tabuleiros identicos mudando apenas 1 unidade -> forca diferente
    let bA = Board(
      level: 8,
      units: @[
        UnitInstance(unitId: CostRange[1][0], star: 2, components: [-1, -1, -1], compCount: 0),
        UnitInstance(unitId: CostRange[4][0], star: 2, components: [-1, -1, -1], compCount: 0)
      ]
    )
    let bB = Board(
      level: 8,
      units: @[
        UnitInstance(unitId: CostRange[1][0], star: 2, components: [-1, -1, -1], compCount: 0),
        UnitInstance(unitId: CostRange[5][0], star: 2, components: [-1, -1, -1], compCount: 0)
      ]
    )
    let fA = forcaTernaria(bA)
    let fB = forcaTernaria(bB)
    check fA != fB

  test "Receitas reais de itens completos casam com vocabulario I:*":
    ativarJulgadoraTernaria("pesos/pesos_ternario_512.bin")
    check NumItems == 44
    var matchedFull = 0
    for i in NumComponents..<NumItems:
      if gTernaryModel.vocab.hasKey("I:" & ItemCatalog[i]):
        inc matchedFull
    check matchedFull == NumItems - NumComponents
    # Testa combinacao BFSword (0) + SparringGloves (7) -> item completo valido
    let comb = ItemRecipe[0][7]
    check comb >= NumComponents
    check gTernaryModel.vocab.hasKey("I:" & ItemCatalog[comb])

  test "MBVM-DB: gravacao e leitura de 10 partidas em .mbvm8k2":
    createDir("trabalho")
    let dbPath = "trabalho/test_tft.mbvm8k2"
    var batch: seq[MatchResult] = @[]
    for idx in 1..10:
      batch.add(simulateMatch(555'u64, idx, forcaRegraFixa))
    salvarPartidasMbvm(dbPath, batch)
    check fileExists(dbPath)
    let resumo = carregarResumoMbvm(dbPath)
    check resumo.matches == 10
    check resumo.boards == 80
    check resumo.edges == 80

  test "Combate mecanico independente: coerencia e determinismo 20/20":
    let bStrong = Board(
      level: 5,
      units: @[
        UnitInstance(unitId: CostRange[3][0], star: 2, components: [8, 10, 13], compCount: 3),
        UnitInstance(unitId: CostRange[4][0], star: 2, components: [23, 19, -1], compCount: 2),
        UnitInstance(unitId: CostRange[2][0], star: 2, components: [26, -1, -1], compCount: 1)
      ]
    )
    let bWeak = Board(
      level: 5,
      units: @[
        UnitInstance(unitId: CostRange[1][0], star: 1, components: [-1, -1, -1], compCount: 0),
        UnitInstance(unitId: CostRange[1][0] + 1, star: 1, components: [-1, -1, -1], compCount: 0),
        UnitInstance(unitId: CostRange[1][0] + 2, star: 1, components: [-1, -1, -1], compCount: 0)
      ]
    )
    var rng0 = initRng(123456'u64)
    let refRes = resolveMechanicalCombat(bStrong, bWeak, rng0)
    check refRes.aWon == true
    check refRes.survivingUnits >= 1
    check refRes.durationSec > 0.0'f32
    for _ in 1..20:
      var rng = initRng(123456'u64)
      let r = resolveMechanicalCombat(bStrong, bWeak, rng)
      check r.aWon == refRes.aWon
      check r.survivingUnits == refRes.survivingUnits
      check r.durationSec == refRes.durationSec

  test "Arena mecanica com juizes mistos gera colocacoes unicas 1..8":
    ativarJulgadoraTernaria("pesos/pesos_ternario_512.bin")
    var judges: array[NumPlayers, JudgeFn]
    var policies: array[NumPlayers, PolicyParams]
    let pol = defaultPolicy()
    for i in 0..<NumPlayers:
      judges[i] = if (i and 1) == 0: forcaTernaria else: forcaRegraFixa
      policies[i] = pol
    let res = simulateArenaMatch(20270102'u64, 1, judges, policies, cmMechanical)
    check placementsAreUnique(res)
    for i in 0..<NumPlayers:
      check res.players[i].reward == res.players[i].placement
