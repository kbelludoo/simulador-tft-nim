## Catalogo e receitas reais de itens completos (CommunityDragon, Nim puro).
## NAO edite manualmente; regenere via trabalho/gerar_itens.nim.

const
  NumItems* = 44

  ItemCatalog*: array[NumItems, string] = [
    "DA_Component_BFSword",
    "DA_Component_RecurveBow",
    "DA_Component_NeedlesslyLargeRod",
    "DA_Component_TearOfTheGoddess",
    "DA_Component_ChainVest",
    "DA_Component_NegatronCloak",
    "DA_Component_GiantsBelt",
    "DA_Component_SparringGloves",
    "DA_RabadonsDeathcap",
    "DA_ArchangelsStaff",
    "DA_WarmogsArmor",
    "DA_TitansResolve",
    "DA_Bloodthirster",
    "DA_SpearOfShojin",
    "DA_SteraksGage",
    "DA_Morellonomicon",
    "DA_SteadfastHeart",
    "DA_SpiritVisage",
    "DA_LastWhisper",
    "DA_GuinsoosRageblade",
    "DA_Crownguard",
    "DA_HandOfJustice",
    "DA_HextechGunblade",
    "DA_InfinityEdge",
    "DA_JeweledGauntlet",
    "DA_Deathblade",
    "DA_DragonsClaw",
    "DA_VoidStaff",
    "DA_BlueBuff",
    "DA_ProtectorsVow",
    "DA_BrambleVest",
    "DA_KrakensFury",
    "DA_SunfireCape",
    "DA_Quicksilver",
    "DA_IonicSpark",
    "DA_Evenshroud",
    "DA_GargoyleStoneplate",
    "DA_ThiefsGloves",
    "DA_AdaptiveHelm",
    "DA_EdgeOfNight",
    "DA_GiantSlayer",
    "DA_StrikersFlail",
    "DA_NashorsTooth",
    "DA_RedBuff"
  ]

  ItemRecipe*: array[NumComponents, array[NumComponents, int]] = [
    [25, 40, 22, 13, 39, 12, 14, 23], # DA_Component_BFSword
    [40, 43, 19, 27, 11, 31, 42, 18], # DA_Component_RecurveBow
    [22, 19, 8, 9, 20, 34, 15, 24], # DA_Component_NeedlesslyLargeRod
    [13, 27, 9, 28, 29, 38, 17, 21], # DA_Component_TearOfTheGoddess
    [39, 11, 20, 29, 30, 36, 32, 16], # DA_Component_ChainVest
    [12, 31, 34, 38, 36, 26, 35, 33], # DA_Component_NegatronCloak
    [14, 42, 15, 17, 32, 35, 10, 41], # DA_Component_GiantsBelt
    [23, 18, 24, 21, 16, 33, 41, 37] # DA_Component_SparringGloves
  ]
