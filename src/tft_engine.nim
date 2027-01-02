## Motor de simulacao offline de TFT (8 jogadores, economia, loja, pool e combate).

import std/[algorithm, math]
import tft_rng, tft_types, tft_judge, tft_policy, tft_combat

type
  CombatMode* = enum
    cmJudgeSigmoid
    cmMechanical

proc calcInterest*(gold: int): int {.inline.} =
  if gold <= 0: 0
  else: min(gold div 10, MaxInterest)

proc streakBonus*(streak: int): int {.inline.} =
  if streak >= 5: 3
  elif streak == 4: 2
  elif streak >= 2: 1
  else: 0

proc initPool*(): Pool =
  for i in 0..<NumUnits:
    result.remaining[i] = PoolByCost[UnitCatalog[i].cost]

proc poolCountByCost*(pool: Pool, cost: int): int =
  let startIdx = CostRange[cost][0]
  let count = CostRange[cost][1]
  for i in startIdx..<(startIdx + count):
    result += pool.remaining[i]

proc takeFromPool*(pool: var Pool, unitId: int): bool {.inline.} =
  if unitId < 0 or unitId >= NumUnits:
    return false
  if pool.remaining[unitId] <= 0:
    return false
  dec pool.remaining[unitId]
  true

proc returnToPool*(pool: var Pool, unitId: int, copies: int) {.inline.} =
  if unitId < 0 or unitId >= NumUnits or copies <= 0:
    return
  let maxCap = PoolByCost[UnitCatalog[unitId].cost]
  pool.remaining[unitId] = min(maxCap, pool.remaining[unitId] + copies)

proc pickUnitFromCost*(pool: Pool, cost: int, rng: var Rng): int =
  let startIdx = CostRange[cost][0]
  let count = CostRange[cost][1]
  var total = 0
  for i in startIdx..<(startIdx + count):
    total += pool.remaining[i]
  if total <= 0:
    return -1
  var pick = rng.nextInt(total)
  for i in startIdx..<(startIdx + count):
    let rem = pool.remaining[i]
    if pick < rem:
      return i
    pick -= rem
  -1

proc rollCost*(level: int, rng: var Rng): int {.inline.} =
  let lv = clamp(level, MinLevel, MaxLevel)
  let r = rng.nextInt(100)
  var acc = 0
  for cost in 1..5:
    acc += ShopOdds[lv][cost]
    if r < acc:
      return cost
  5

proc rollShop*(pool: Pool, level: int, rng: var Rng): array[ShopSize, int] =
  ## Sorteia 5 cartas da loja segundo probabilidades oficiais e pool disponivel.
  ## Nao decrementa o pool ao exibir na loja (decrementa ao comprar), mantendo
  ## independencia de amostragem em testes e evitando vazamento se o jogador sair.
  for slot in 0..<ShopSize:
    let targetCost = rollCost(level, rng)
    var uid = pickUnitFromCost(pool, targetCost, rng)
    if uid < 0:
      # Fallback caso o custo sorteado tenha esgotado no pool
      for delta in 1..4:
        if targetCost - delta >= 1:
          uid = pickUnitFromCost(pool, targetCost - delta, rng)
          if uid >= 0: break
        if targetCost + delta <= 5:
          uid = pickUnitFromCost(pool, targetCost + delta, rng)
          if uid >= 0: break
    result[slot] = uid

proc addComponent(u: var UnitInstance, comp: int): bool {.inline.} =
  if comp < 0 or comp >= NumItems: return false
  # Se for componente base e a unidade ja tiver outro componente base, combina no item completo real
  if comp < NumComponents:
    for i in 0..<u.compCount:
      let prev = u.components[i]
      if prev >= 0 and prev < NumComponents:
        let combined = ItemRecipe[prev][comp]
        if combined >= NumComponents:
          u.components[i] = combined
          return true
  if u.compCount >= MaxItemsPerUnit: return false
  u.components[u.compCount] = comp
  inc u.compCount
  true

proc mergeComponents(dst: var UnitInstance, src: UnitInstance, overflow: var seq[int]) =
  for i in 0..<src.compCount:
    if not addComponent(dst, src.components[i]):
      overflow.add(src.components[i])

proc countCopies(p: Player, unitId, star: int): int =
  for u in p.board:
    if u.unitId == unitId and u.star == star: inc result
  for u in p.bench:
    if u.unitId == unitId and u.star == star: inc result

proc removeCopies(p: var Player, unitId, star, needed: int, kept: var UnitInstance, overflow: var seq[int]): bool =
  var removed = 0
  var placedOnBoard = false
  # Primeiro remove do tabuleiro (para preservar posicao se alguma estiver la)
  var i = 0
  while i < p.board.len and removed < needed:
    if p.board[i].unitId == unitId and p.board[i].star == star:
      mergeComponents(kept, p.board[i], overflow)
      p.board.delete(i)
      inc removed
      placedOnBoard = true
    else:
      inc i
  # Depois do banco
  i = 0
  while i < p.bench.len and removed < needed:
    if p.bench[i].unitId == unitId and p.bench[i].star == star:
      mergeComponents(kept, p.bench[i], overflow)
      p.bench.delete(i)
      inc removed
    else:
      inc i
  placedOnBoard

proc tryUpgrade*(p: var Player, unitId: int): bool =
  ## Funde 3 copias de mesmo unitId/estrela (1->2, 2->3). Retorna true se fundiu.
  var mergedAny = false
  for star in 1..2:
    while p.countCopies(unitId, star) >= 3:
      var upgraded = UnitInstance(unitId: unitId, star: star + 1, components: [-1, -1, -1], compCount: 0)
      var overflow: seq[int] = @[]
      let wasOnBoard = removeCopies(p, unitId, star, 3, upgraded, overflow)
      for c in overflow:
        p.itemBag.add(c)
      if wasOnBoard and p.board.len < p.level:
        p.board.add(upgraded)
      elif p.bench.len < BenchSize:
        p.bench.add(upgraded)
      else:
        p.board.add(upgraded)
      mergedAny = true
  mergedAny

proc countOwnedCopies(p: Player, unitId: int): int =
  for u in p.board:
    if u.unitId == unitId: result += copiesForStar(u.star)
  for u in p.bench:
    if u.unitId == unitId: result += copiesForStar(u.star)

proc buyUnit*(p: var Player, pool: var Pool, shopSlot: int): bool =
  if shopSlot < 0 or shopSlot >= ShopSize:
    return false
  let uid = p.shop[shopSlot]
  if uid < 0 or uid >= NumUnits:
    return false
  let cost = UnitCatalog[uid].cost
  if p.gold < cost:
    return false
  if pool.remaining[uid] <= 0:
    p.shop[shopSlot] = -1
    return false
  let willUpgrade = p.countCopies(uid, 1) >= 2
  if p.bench.len >= BenchSize and not willUpgrade:
    return false

  discard takeFromPool(pool, uid)
  p.gold -= cost
  p.shop[shopSlot] = -1
  let inst = UnitInstance(unitId: uid, star: 1, components: [-1, -1, -1], compCount: 0)
  p.bench.add(inst)
  discard tryUpgrade(p, uid)
  true

proc sellBenchUnit*(p: var Player, pool: var Pool, benchIdx: int): bool =
  if benchIdx < 0 or benchIdx >= p.bench.len:
    return false
  let u = p.bench[benchIdx]
  p.gold += sellValue(UnitCatalog[u.unitId].cost, u.star)
  for i in 0..<u.compCount:
    p.itemBag.add(u.components[i])
  returnToPool(pool, u.unitId, copiesForStar(u.star))
  p.bench.delete(benchIdx)
  true

proc sellBoardUnit*(p: var Player, pool: var Pool, boardIdx: int): bool =
  if boardIdx < 0 or boardIdx >= p.board.len:
    return false
  let u = p.board[boardIdx]
  p.gold += sellValue(UnitCatalog[u.unitId].cost, u.star)
  for i in 0..<u.compCount:
    p.itemBag.add(u.components[i])
  returnToPool(pool, u.unitId, copiesForStar(u.star))
  p.board.delete(boardIdx)
  true

proc addXp*(p: var Player, amount: int) =
  if p.level >= MaxLevel:
    return
  p.xp += amount
  while p.level < MaxLevel and p.xp >= XpToNextLevel[p.level]:
    p.xp -= XpToNextLevel[p.level]
    inc p.level
  if p.level >= MaxLevel:
    p.xp = 0

proc buyXp*(p: var Player): bool =
  if p.level >= MaxLevel or p.gold < XpCost:
    return false
  p.gold -= XpCost
  addXp(p, XpAmount)
  true

proc unitBaseScore(u: UnitInstance): float64 {.inline.} =
  float64(UnitCatalog[u.unitId].cost) * starMultiplier(u.star) * (1.0 + 0.10 * float64(u.compCount))

proc deployBestBoard*(p: var Player, judge: JudgeFn) =
  ## Organiza as melhores unidades entre tabuleiro e banco ate o limite do nivel.
  var all: seq[UnitInstance] = newSeqOfCap[UnitInstance](p.board.len + p.bench.len)
  for u in p.board: all.add(u)
  for u in p.bench: all.add(u)
  all.sort(proc(a, b: UnitInstance): int =
    cmp(unitBaseScore(b), unitBaseScore(a))
  )

  p.board.setLen(0)
  p.bench.setLen(0)
  for i in 0..<all.len:
    if p.board.len < p.level:
      p.board.add(all[i])
    elif p.bench.len < BenchSize:
      p.bench.add(all[i])
    else:
      p.bench.add(all[i])

  # Equipar componentes pendentes nas unidades mais fortes do tabuleiro
  if p.itemBag.len > 0 and p.board.len > 0:
    var bIdx = 0
    while p.itemBag.len > 0:
      var placed = false
      for _ in 0..<p.board.len:
        let idx = bIdx mod p.board.len
        inc bIdx
        if addComponent(p.board[idx], p.itemBag[^1]):
          discard p.itemBag.pop()
          placed = true
          break
      if not placed:
        break

  p.lastPower = judge(Board(units: p.board, level: p.level))

  # Ajuste guloso guiado pela julgadora: testa trocar as 2 unidades mais fracas
  # do tabuleiro por unidades do banco para fechar sinergias reais.
  if p.bench.len > 0 and p.board.len > 0:
    let maxCheckBoard = min(2, p.board.len)
    let maxCheckBench = min(4, p.bench.len)
    for offset in 0..<maxCheckBoard:
      let bIdx = p.board.len - 1 - offset
      var bestBench = -1
      var bestPower = p.lastPower
      for k in 0..<maxCheckBench:
        swap(p.board[bIdx], p.bench[k])
        let pw = judge(Board(units: p.board, level: p.level))
        swap(p.board[bIdx], p.bench[k])
        if pw > bestPower + 1e-4:
          bestPower = pw
          bestBench = k
      if bestBench >= 0:
        swap(p.board[bIdx], p.bench[bestBench])
        p.lastPower = bestPower

proc evalShopBuyScore(p: Player, uid: int, judge: JudgeFn, pol: PolicyParams): float64 =
  let cost = UnitCatalog[uid].cost
  let curOwned = p.countOwnedCopies(uid)
  var score = float64(cost) * pol.wCost
  if curOwned == 2:
    score += pol.wStar2 # fecha 2 estrelas
  elif curOwned == 1:
    score += pol.wPair  # par
  elif curOwned == 5 or curOwned == 8:
    score += pol.wStar3 # perto de 3 estrelas
  elif curOwned == 0 and p.board.len < p.level:
    score += pol.wFillBoard

  # Bonus de sinergia: premia cartas que compartilham traits com o tabuleiro atual
  let ut = UnitCatalog[uid].traits
  var matchedTrait0 = false
  var matchedTrait1 = false
  for u in p.board:
    let bt = UnitCatalog[u.unitId].traits
    if bt[0] == ut[0] or bt[1] == ut[0]: matchedTrait0 = true
    if bt[0] == ut[1] or bt[1] == ut[1]: matchedTrait1 = true
  if matchedTrait0: score += 2.5
  if matchedTrait1: score += 2.5

  # Avalia ganho marginal com a julgadora se couber no tabuleiro
  if p.board.len < p.level and pol.wJudgeDelta > 0.0:
    let basePower = p.lastPower
    var tempUnits = p.board
    tempUnits.add(UnitInstance(unitId: uid, star: 1, components: [-1, -1, -1], compCount: 0))
    let delta = judge(Board(units: tempUnits, level: p.level)) - basePower
    score += delta * pol.wJudgeDelta
  score

proc playPlanningPhase(p: var Player, pool: var Pool, rng: var Rng, round: int,
                       judge: JudgeFn, pol: PolicyParams) =
  # Compra XP em marcos usuais de nivel mantendo economia
  let adjRound = round + int(pol.levelShift)
  let targetLevel =
    if adjRound >= 25: 9
    elif adjRound >= 20: 8
    elif adjRound >= 15: 7
    elif adjRound >= 10: 6
    elif adjRound >= 6: 5
    elif adjRound >= 4: 4
    else: p.level

  let reserveGold = if p.hp <= int(pol.panicHp): 0 elif round <= 6: 0 else: int(pol.reserveGold)
  while p.level < targetLevel and p.gold - XpCost >= reserveGold:
    if not buyXp(p): break

  # Se tiver mais ouro que lateLevelGold e nivel < 10 no late game, sobe nivel
  if p.gold >= int(pol.lateLevelGold) and p.level < MaxLevel and round >= 12:
    discard buyXp(p)

  let maxPasses = max(3, 1 + int(pol.maxRerolls) * 2)
  let minBuy = int(pol.minBuyGold)
  # Avalia loja e compra cartas que aumentam forca ou formam pares/estrelas
  for passIdx in 0..<maxPasses:
    var boughtInPass = true
    while boughtInPass:
      boughtInPass = false
      var bestSlot = -1
      var bestScore = 0.0
      for s in 0..<ShopSize:
        let uid = p.shop[s]
        if uid < 0: continue
        # A loja nao reserva copias no pool. Depois de uma compra, uma
        # duplicata pode estar esgotada; descarte-a antes de pontuar,
        # sem encerrar as compras das outras cartas disponiveis.
        if uid >= NumUnits or pool.remaining[uid] <= 0:
          p.shop[s] = -1
          continue
        let cost = UnitCatalog[uid].cost
        if p.gold < cost: continue
        let willUpgrade = p.countCopies(uid, 1) >= 2
        if p.bench.len >= BenchSize and not willUpgrade: continue
        let isUrgent = p.board.len < p.level or willUpgrade or p.hp <= int(pol.rerollPanicHp)
        if not isUrgent and p.gold - cost < minBuy and round >= 5:
          continue
        let sc = evalShopBuyScore(p, uid, judge, pol)
        if sc > bestScore:
          bestScore = sc
          bestSlot = s
      if bestSlot >= 0 and bestScore > 0.0:
        if buyUnit(p, pool, bestSlot):
          deployBestBoard(p, judge)
          boughtInPass = true

    # Vende unidades fracas do banco se banco estiver cheio
    if p.bench.len >= BenchSize:
      var worstIdx = 0
      var worstVal = unitBaseScore(p.bench[0])
      for i in 1..<p.bench.len:
        let v = unitBaseScore(p.bench[i])
        if v < worstVal:
          worstVal = v
          worstIdx = i
      discard sellBenchUnit(p, pool, worstIdx)

    if passIdx + 1 >= maxPasses:
      break
    # Reroll com economia ou desespero
    let canReroll = (p.gold > int(pol.rerollGold) and round >= 8) or (p.hp <= int(pol.rerollPanicHp) and p.gold >= 6)
    if canReroll and p.gold >= RerollCost:
      p.gold -= RerollCost
      p.shop = rollShop(pool, p.level, rng)
    else:
      break

  deployBestBoard(p, judge)

proc returnPlayerToPool(p: Player, pool: var Pool) =
  for u in p.board:
    returnToPool(pool, u.unitId, copiesForStar(u.star))
  for u in p.bench:
    returnToPool(pool, u.unitId, copiesForStar(u.star))

proc stageBaseDamage(round: int): int {.inline.} =
  if round <= 5: 0
  elif round <= 10: 1
  elif round <= 16: 3
  elif round <= 22: 5
  elif round <= 28: 7
  elif round <= 34: 10
  else: 13

proc componentsForRound(round: int): int {.inline.} =
  case round
  of 1, 2, 3: 3
  of 6, 10, 14, 18, 22, 26, 30, 34: 2
  else: 0

proc initPlayer(id: int, seed: uint64, matchIndex: int): Player =
  result.id = id
  result.puuid = "sim-" & $seed & "-" & $matchIndex & "-p" & $id
  result.hp = StartingHp
  result.gold = StartingGold
  result.level = StartingLevel
  result.xp = 0
  result.alive = true
  result.placement = 0
  for s in 0..<ShopSize:
    result.shop[s] = -1

proc simulateArenaMatch*(seed: uint64, matchIndex: int,
                         judges: array[NumPlayers, JudgeFn],
                         policies: array[NumPlayers, PolicyParams],
                         combatMode: CombatMode = cmMechanical): MatchResult =
  var rng = initRng(seed xor (uint64(matchIndex) * 0x9E3779B97F4A7C15'u64))
  var pool = initPool()
  var players: array[NumPlayers, Player]
  for i in 0..<NumPlayers:
    players[i] = initPlayer(i, seed, matchIndex)

  var nextPlacement = NumPlayers
  var round = 0
  var gameLength = 0.0

  while nextPlacement > 1 and round < MaxRounds:
    inc round
    gameLength += 45.0

    # Fase de renda, XP passivo, componente de item e loja
    for i in 0..<NumPlayers:
      if not players[i].alive: continue
      if round > 1:
        let baseIncome = 5
        let interest = calcInterest(players[i].gold)
        let streak = streakBonus(max(players[i].winStreak, players[i].lossStreak))
        players[i].gold += baseIncome + interest + streak
        addXp(players[i], 2)
      let dropN = componentsForRound(round)
      for _ in 0..<dropN:
        players[i].itemBag.add(rng.nextInt(NumComponents))
      players[i].shop = rollShop(pool, players[i].level, rng)
      playPlanningPhase(players[i], pool, rng, round, judges[i], policies[i])

    # Pareamento deterministico dos vivos
    var aliveIds: array[NumPlayers, int]
    var aliveCount = 0
    for i in 0..<NumPlayers:
      if players[i].alive:
        aliveIds[aliveCount] = i
        inc aliveCount

    # Embaralha Fisher-Yates
    for i in countdown(aliveCount - 1, 1):
      let j = rng.nextInt(i + 1)
      swap(aliveIds[i], aliveIds[j])

    let baseDmg = stageBaseDamage(round)
    var elimOrder: seq[tuple[hp: int, power: float64, id: int, killer: int]] = @[]

    var pairIdx = 0
    while pairIdx + 1 < aliveCount:
      let a = aliveIds[pairIdx]
      let b = aliveIds[pairIdx + 1]
      pairIdx += 2

      var aWon: bool
      var winUnitsLeft: int
      if combatMode == cmMechanical:
        let cr = resolveMechanicalCombat(
          Board(units: players[a].board, level: players[a].level),
          Board(units: players[b].board, level: players[b].level),
          rng
        )
        aWon = cr.aWon
        winUnitsLeft = clamp(cr.survivingUnits, 1, 6)
      else:
        let diffAB = clamp(players[a].lastPower - players[b].lastPower, -20.0, 20.0)
        let probA = 1.0 / (1.0 + exp(-diffAB))
        aWon = rng.nextFloat() < probA
        let loserIdx = if aWon: b else: a
        winUnitsLeft = clamp((if aWon: players[a].board.len else: players[b].board.len) -
                             (if abs(diffAB) < 0.8: max(1, players[loserIdx].board.len - 1) else: players[loserIdx].board.len div 2), 1, 4)

      let winner = if aWon: a else: b
      let loser = if aWon: b else: a
      let dmg = max(1, baseDmg + winUnitsLeft)

      players[winner].gold += 1
      inc players[winner].winStreak
      players[winner].lossStreak = 0
      players[winner].totalDamageToPlayers += dmg

      players[loser].hp -= dmg
      inc players[loser].lossStreak
      players[loser].winStreak = 0

      if players[loser].hp <= 0:
        elimOrder.add((players[loser].hp, players[loser].lastPower, loser, winner))

    # Se numero impar de vivos, o ultimo enfrenta um "fantasma" do primeiro
    if aliveCount mod 2 == 1:
      let solo = aliveIds[aliveCount - 1]
      let ghost = aliveIds[0]
      var soloWon: bool
      var lossUnits: int
      if combatMode == cmMechanical:
        let cr = resolveMechanicalCombat(
          Board(units: players[solo].board, level: players[solo].level),
          Board(units: players[ghost].board, level: players[ghost].level),
          rng
        )
        soloWon = cr.aWon
        lossUnits = clamp(cr.survivingUnits, 1, 6)
      else:
        let diffSG = clamp(players[solo].lastPower - players[ghost].lastPower, -20.0, 20.0)
        let probS = 1.0 / (1.0 + exp(-diffSG))
        soloWon = rng.nextFloat() < probS
        lossUnits = max(1, players[ghost].board.len div 2)

      if soloWon:
        players[solo].gold += 1
        inc players[solo].winStreak
        players[solo].lossStreak = 0
      else:
        let dmg = max(1, baseDmg + lossUnits)
        players[solo].hp -= dmg
        inc players[solo].lossStreak
        players[solo].winStreak = 0
        if players[solo].hp <= 0:
          elimOrder.add((players[solo].hp, players[solo].lastPower, solo, -1))

    # Ordena eliminados da rodada: menor HP recebe pior colocacao primeiro
    if elimOrder.len > 0:
      elimOrder.sort(proc(x, y: tuple[hp: int, power: float64, id: int, killer: int]): int =
        result = cmp(x.hp, y.hp)
        if result == 0: result = cmp(x.power, y.power)
        if result == 0: result = cmp(x.id, y.id)
      )
      for item in elimOrder:
        let pid = item.id
        if not players[pid].alive: continue
        players[pid].alive = false
        players[pid].hp = max(0, players[pid].hp)
        players[pid].lastRound = round
        players[pid].placement = nextPlacement
        players[pid].timeEliminated = gameLength
        if item.killer >= 0:
          inc players[item.killer].playersEliminated
        returnPlayerToPool(players[pid], pool)
        dec nextPlacement

  # Qualquer jogador ainda vivo recebe as melhores colocacoes restantes (1..nextPlacement)
  var survivors: seq[tuple[hp: int, power: float64, id: int]] = @[]
  for i in 0..<NumPlayers:
    if players[i].alive:
      survivors.add((players[i].hp, players[i].lastPower, i))
  survivors.sort(proc(x, y: tuple[hp: int, power: float64, id: int]): int =
    result = cmp(y.hp, x.hp)
    if result == 0: result = cmp(y.power, x.power)
    if result == 0: result = cmp(x.id, y.id)
  )
  var topPos = 1
  for s in survivors:
    let pid = s.id
    players[pid].lastRound = round
    players[pid].placement = topPos
    players[pid].timeEliminated = gameLength
    inc topPos

  result.matchId = "SIM_" & $seed & "_" & $matchIndex
  result.seed = seed
  result.rounds = round
  result.gameLength = gameLength

  for i in 0..<NumPlayers:
    let p = players[i]
    result.players[i] = PlayerResult(
      id: p.id,
      puuid: p.puuid,
      goldLeft: p.gold,
      lastRound: p.lastRound,
      level: p.level,
      placement: p.placement,
      reward: p.placement,
      playersEliminated: p.playersEliminated,
      totalDamageToPlayers: p.totalDamageToPlayers,
      timeEliminated: p.timeEliminated,
      finalPower: p.lastPower,
      units: p.board,
      traits: calcTraits(Board(units: p.board, level: p.level))
    )

proc simulateMatchWithPolicies*(seed: uint64, matchIndex: int,
                                judge: JudgeFn,
                                policies: array[NumPlayers, PolicyParams]): MatchResult =
  var judges: array[NumPlayers, JudgeFn]
  for i in 0..<NumPlayers:
    judges[i] = judge
  simulateArenaMatch(seed, matchIndex, judges, policies, cmJudgeSigmoid)

proc simulateMatch*(seed: uint64, matchIndex: int = 1, judge: JudgeFn = forcaRegraFixa): MatchResult =
  var policies: array[NumPlayers, PolicyParams]
  let def = defaultPolicy()
  for i in 0..<NumPlayers:
    policies[i] = def
  simulateMatchWithPolicies(seed, matchIndex, judge, policies)
