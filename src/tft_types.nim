## Tipos, tabelas oficiais e catalogo do simulador offline de TFT.

const
  NumPlayers* = 8
  ShopSize* = 5
  BenchSize* = 9
  MaxLevel* = 10
  MinLevel* = 1
  MaxRounds* = 60
  MaxItemsPerUnit* = 3
  MaxInterest* = 5
  StartingHp* = 100
  StartingGold* = 4
  StartingLevel* = 2
  XpCost* = 4
  XpAmount* = 4
  RerollCost* = 2
  NumUnits* = 60
  NumTraits* = 12
  NumComponents* = 8

  PoolByCost*: array[1..5, int] = [30, 25, 18, 10, 10]

  ShopOdds*: array[1..10, array[1..5, int]] = [
    [100,  0,  0,  0,  0], # Nivel 1
    [100,  0,  0,  0,  0], # Nivel 2
    [ 75, 25,  0,  0,  0], # Nivel 3
    [ 55, 30, 15,  0,  0], # Nivel 4
    [ 45, 33, 20,  2,  0], # Nivel 5
    [ 30, 40, 25,  5,  0], # Nivel 6
    [ 19, 30, 40, 10,  1], # Nivel 7
    [ 17, 24, 32, 24,  3], # Nivel 8
    [ 15, 18, 25, 30, 12], # Nivel 9
    [  5, 10, 20, 40, 25]  # Nivel 10
  ]

  XpToNextLevel*: array[1..9, int] = [
    2,   # 1 -> 2
    2,   # 2 -> 3
    6,   # 3 -> 4
    10,  # 4 -> 5
    20,  # 5 -> 6
    36,  # 6 -> 7
    48,  # 7 -> 8
    76,  # 8 -> 9
    84   # 9 -> 10
  ]

  # Dano base por estagio aproximado (rodada -> dano base ao perder)
  ComponentCatalog*: array[NumComponents, string] = [
    "TFT_Item_BFSword",
    "TFT_Item_RecurveBow",
    "TFT_Item_NeedlesslyLargeRod",
    "TFT_Item_TearOfTheGoddess",
    "TFT_Item_ChainVest",
    "TFT_Item_NegatronCloak",
    "TFT_Item_GiantsBelt",
    "TFT_Item_SparringGloves"
  ]

type
  TraitDef* = object
    id*: int
    name*: string
    breakpoints*: array[3, int]
    bpCount*: int

  UnitDef* = object
    id*: int
    characterId*: string
    cost*: int
    traits*: array[2, int]

  UnitInstance* = object
    unitId*: int
    star*: int
    components*: array[MaxItemsPerUnit, int] # indice em ComponentCatalog, ou -1
    compCount*: int

  Board* = object
    units*: seq[UnitInstance]
    level*: int

  TraitStatus* = object
    name*: string
    numUnits*: int
    style*: int
    tierCurrent*: int
    tierTotal*: int

  JudgeFn* = proc(board: Board): float64 {.nimcall.}

  Pool* = object
    remaining*: array[NumUnits, int]

  Player* = object
    id*: int
    puuid*: string
    hp*: int
    gold*: int
    level*: int
    xp*: int
    winStreak*: int
    lossStreak*: int
    alive*: bool
    lastRound*: int
    placement*: int
    playersEliminated*: int
    totalDamageToPlayers*: int
    timeEliminated*: float64
    shop*: array[ShopSize, int] # unitId ou -1
    board*: seq[UnitInstance]
    bench*: seq[UnitInstance]
    itemBag*: seq[int] # componentes aguardando equipar
    lastPower*: float64

  PlayerResult* = object
    id*: int
    puuid*: string
    goldLeft*: int
    lastRound*: int
    level*: int
    placement*: int
    reward*: int
    playersEliminated*: int
    totalDamageToPlayers*: int
    timeEliminated*: float64
    finalPower*: float64
    units*: seq[UnitInstance]
    traits*: seq[TraitStatus]

  MatchResult* = object
    matchId*: string
    seed*: uint64
    rounds*: int
    gameLength*: float64
    players*: array[NumPlayers, PlayerResult]

const
  TraitCatalog*: array[NumTraits, TraitDef] = [
    TraitDef(id: 0,  name: "TFT_Sim_Guardian",   breakpoints: [2, 4, 6], bpCount: 3),
    TraitDef(id: 1,  name: "TFT_Sim_Striker",    breakpoints: [2, 4, 6], bpCount: 3),
    TraitDef(id: 2,  name: "TFT_Sim_Mage",       breakpoints: [2, 4, 6], bpCount: 3),
    TraitDef(id: 3,  name: "TFT_Sim_Bruiser",    breakpoints: [2, 4, 6], bpCount: 3),
    TraitDef(id: 4,  name: "TFT_Sim_Ranger",     breakpoints: [2, 4, 6], bpCount: 3),
    TraitDef(id: 5,  name: "TFT_Sim_Assassin",   breakpoints: [2, 4, 6], bpCount: 3),
    TraitDef(id: 6,  name: "TFT_Sim_Solar",      breakpoints: [2, 3, 5], bpCount: 3),
    TraitDef(id: 7,  name: "TFT_Sim_Lunar",      breakpoints: [2, 3, 5], bpCount: 3),
    TraitDef(id: 8,  name: "TFT_Sim_Iron",       breakpoints: [2, 4, 6], bpCount: 3),
    TraitDef(id: 9,  name: "TFT_Sim_Storm",      breakpoints: [2, 3, 5], bpCount: 3),
    TraitDef(id: 10, name: "TFT_Sim_Wild",       breakpoints: [2, 4, 6], bpCount: 3),
    TraitDef(id: 11, name: "TFT_Sim_Chrono",     breakpoints: [2, 4, 6], bpCount: 3)
  ]

proc buildUnitCatalog(): array[NumUnits, UnitDef] =
  # 13 custo 1, 13 custo 2, 13 custo 3, 12 custo 4, 9 custo 5 = 60 unidades
  const counts: array[1..5, int] = [13, 13, 13, 12, 9]
  var idx = 0
  for cost in 1..5:
    for j in 0..<counts[cost]:
      let t0 = (idx) mod 6            # classe (0..5)
      let t1 = 6 + ((idx div 2) mod 6) # origem (6..11)
      result[idx] = UnitDef(
        id: idx,
        characterId: "TFT_Sim_C" & $cost & "_U" & $idx,
        cost: cost,
        traits: [t0, t1]
      )
      inc idx

const
  UnitCatalog*: array[NumUnits, UnitDef] = buildUnitCatalog()

proc buildCostIndices(): array[1..5, array[2, int]] =
  # [inicio, quantidade] de cada custo em UnitCatalog (contiguo)
  result[1] = [0, 13]
  result[2] = [13, 13]
  result[3] = [26, 13]
  result[4] = [39, 12]
  result[5] = [51, 9]

const
  CostRange*: array[1..5, array[2, int]] = buildCostIndices()

proc copiesForStar*(star: int): int {.inline.} =
  case star
  of 1: 1
  of 2: 3
  of 3: 9
  else: 1

proc sellValue*(cost, star: int): int {.inline.} =
  if star <= 1:
    return cost
  elif star == 2:
    if cost == 1: 3 else: cost * 3 - 1
  else:
    if cost == 1: 9 else: cost * 9 - 1
