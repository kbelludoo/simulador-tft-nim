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
  NumUnits* = 94
  NumTraits* = 49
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

include tft_catalog_real
include tft_items_real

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
