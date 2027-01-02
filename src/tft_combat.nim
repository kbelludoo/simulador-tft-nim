## Motor de combate mecanico independente para TFT (zero dependencia de tft_ternary).
## Usa apenas os 94 stats reais do Set 19 (UnitStatsCatalog), 44 itens reais
## (ItemCatalog) e breakpoints reais de sinergias (TraitCatalog).

import tft_types, tft_stats_real, tft_rng

const
  MaxCombatUnits* = 12
  CombatDt = 0.25'f32
  MaxCombatTicks = 180 # 45.0s

type
  CombatResult* = object
    aWon*: bool
    survivingUnits*: int
    durationSec*: float32

  CombatUnit = object
    alive: bool
    cost: int
    star: int
    isFrontline: bool
    hp: float32
    maxHp: float32
    shield: float32
    startShieldPct: float32
    ad: float32
    armor: float32
    mr: float32
    attackSpeed: float32
    mana: float32
    maxMana: float32
    spellPower: float32
    critMult: float32
    lifesteal: float32
    shojinMana: float32
    asRamp: float32
    apRamp: float32
    burnDps: float32
    regenPct: float32
    dmgReduce: float32
    armorShred: float32
    mrShred: float32
    atkAcc: float32
    targetIdx: int
    hasEdgeOfNight: bool
    edgeTriggered: bool

proc applyItemBonuses(cu: var CombatUnit, itemId: int) {.inline.} =
  case itemId
  # Componentes base (0..7)
  of 0: cu.ad += 10.0'f32                          # BFSword
  of 1: cu.attackSpeed += 0.10'f32                 # RecurveBow
  of 2: cu.spellPower += 0.10'f32                  # NeedlesslyLargeRod
  of 3: cu.mana += 15.0'f32                        # TearOfTheGoddess
  of 4: cu.armor += 20.0'f32                       # ChainVest
  of 5: cu.mr += 20.0'f32                          # NegatronCloak
  of 6: cu.maxHp += 150.0'f32                      # GiantsBelt
  of 7: cu.critMult += 0.08'f32                    # SparringGloves
  # Itens completos (8..43)
  of 8: cu.spellPower += 0.50'f32                  # RabadonsDeathcap
  of 9:                                            # ArchangelsStaff
    cu.spellPower += 0.20'f32
    cu.mana += 15.0'f32
    cu.apRamp += 0.05'f32
  of 10: cu.maxHp += 600.0'f32                     # WarmogsArmor
  of 11:                                           # TitansResolve
    cu.armor += 25.0'f32
    cu.mr += 25.0'f32
    cu.ad += 18.0'f32
    cu.spellPower += 0.22'f32
  of 12:                                           # Bloodthirster
    cu.ad += 16.0'f32
    cu.spellPower += 0.15'f32
    cu.mr += 20.0'f32
    cu.lifesteal += 0.20'f32
    cu.startShieldPct += 0.20'f32
  of 13:                                           # SpearOfShojin
    cu.ad += 15.0'f32
    cu.spellPower += 0.20'f32
    cu.mana += 15.0'f32
    cu.shojinMana += 5.0'f32
  of 14:                                           # SteraksGage
    cu.maxHp += 250.0'f32
    cu.ad += 30.0'f32
    cu.startShieldPct += 0.18'f32
  of 15:                                           # Morellonomicon
    cu.maxHp += 150.0'f32
    cu.spellPower += 0.25'f32
    cu.attackSpeed += 0.10'f32
    cu.burnDps += 0.015'f32
  of 16:                                           # SteadfastHeart
    cu.maxHp += 250.0'f32
    cu.armor += 25.0'f32
    cu.dmgReduce += 0.10'f32
  of 17:                                           # SpiritVisage
    cu.maxHp += 220.0'f32
    cu.mana += 15.0'f32
    cu.regenPct += 0.025'f32
  of 18:                                           # LastWhisper
    cu.ad += 12.0'f32
    cu.attackSpeed += 0.20'f32
    cu.critMult += 0.12'f32
    cu.armorShred += 0.25'f32
  of 19:                                           # GuinsoosRageblade
    cu.attackSpeed += 0.15'f32
    cu.spellPower += 0.10'f32
    cu.asRamp += 0.05'f32
  of 20:                                           # Crownguard
    cu.maxHp += 150.0'f32
    cu.armor += 25.0'f32
    cu.spellPower += 0.20'f32
    cu.startShieldPct += 0.25'f32
  of 21:                                           # HandOfJustice
    cu.mana += 15.0'f32
    cu.ad += 14.0'f32
    cu.spellPower += 0.20'f32
    cu.critMult += 0.08'f32
    cu.lifesteal += 0.15'f32
  of 22:                                           # HextechGunblade
    cu.ad += 14.0'f32
    cu.spellPower += 0.20'f32
    cu.lifesteal += 0.22'f32
  of 23:                                           # InfinityEdge
    cu.ad += 26.0'f32
    cu.critMult += 0.24'f32
  of 24:                                           # JeweledGauntlet
    cu.spellPower += 0.35'f32
    cu.critMult += 0.20'f32
  of 25:                                           # Deathblade
    cu.ad += 40.0'f32
  of 26:                                           # DragonsClaw
    cu.mr += 65.0'f32
    cu.maxHp += 120.0'f32
    cu.regenPct += 0.025'f32
  of 27:                                           # VoidStaff
    cu.attackSpeed += 0.15'f32
    cu.mana += 15.0'f32
    cu.spellPower += 0.15'f32
    cu.mrShred += 0.25'f32
  of 28:                                           # BlueBuff
    cu.mana += 30.0'f32
    cu.ad += 12.0'f32
    cu.spellPower += 0.20'f32
    cu.maxMana = max(20.0'f32, cu.maxMana - 10.0'f32)
  of 29:                                           # ProtectorsVow
    cu.armor += 25.0'f32
    cu.mana += 30.0'f32
    cu.startShieldPct += 0.22'f32
  of 30:                                           # BrambleVest
    cu.armor += 65.0'f32
    cu.maxHp += 120.0'f32
    cu.dmgReduce += 0.06'f32
  of 31:                                           # KrakensFury
    cu.ad += 18.0'f32
    cu.attackSpeed += 0.15'f32
    cu.mr += 20.0'f32
    cu.asRamp += 0.035'f32
  of 32:                                           # SunfireCape
    cu.maxHp += 260.0'f32
    cu.armor += 25.0'f32
    cu.burnDps += 0.015'f32
  of 33:                                           # Quicksilver
    cu.attackSpeed += 0.30'f32
    cu.mr += 20.0'f32
    cu.critMult += 0.08'f32
  of 34:                                           # IonicSpark
    cu.maxHp += 180.0'f32
    cu.mr += 30.0'f32
    cu.spellPower += 0.15'f32
    cu.mrShred += 0.25'f32
  of 35:                                           # Evenshroud
    cu.maxHp += 250.0'f32
    cu.mr += 25.0'f32
    cu.armor += 20.0'f32
    cu.armorShred += 0.25'f32
  of 36:                                           # GargoyleStoneplate
    cu.armor += 45.0'f32
    cu.mr += 45.0'f32
    cu.maxHp += 150.0'f32
  of 37:                                           # ThiefsGloves (media de 2 itens)
    cu.maxHp += 200.0'f32
    cu.ad += 16.0'f32
    cu.spellPower += 0.18'f32
    cu.attackSpeed += 0.14'f32
    cu.critMult += 0.14'f32
    cu.armor += 20.0'f32
    cu.mr += 20.0'f32
  of 38:                                           # AdaptiveHelm
    cu.mana += 15.0'f32
    cu.mr += 25.0'f32
    cu.armor += 15.0'f32
    cu.spellPower += 0.18'f32
    cu.shojinMana += 3.0'f32
  of 39:                                           # EdgeOfNight
    cu.ad += 15.0'f32
    cu.armor += 20.0'f32
    cu.hasEdgeOfNight = true
  of 40:                                           # GiantSlayer
    cu.ad += 22.0'f32
    cu.attackSpeed += 0.15'f32
    cu.spellPower += 0.15'f32
  of 41:                                           # StrikersFlail
    cu.maxHp += 180.0'f32
    cu.attackSpeed += 0.15'f32
    cu.critMult += 0.16'f32
    cu.spellPower += 0.12'f32
  of 42:                                           # NashorsTooth
    cu.maxHp += 150.0'f32
    cu.spellPower += 0.25'f32
    cu.attackSpeed += 0.30'f32
  of 43:                                           # RedBuff
    cu.attackSpeed += 0.35'f32
    cu.burnDps += 0.015'f32
  else:
    discard

proc buildTeam(board: Board, team: var array[MaxCombatUnits, CombatUnit]): int =
  var seen: array[NumUnits, bool]
  var traitCounts: array[NumTraits, int]
  var n = 0

  for u in board.units:
    if n >= MaxCombatUnits: break
    if u.unitId < 0 or u.unitId >= NumUnits: continue
    let st = UnitStatsCatalog[u.unitId]
    let star = clamp(u.star, 1, 3)
    let hpMult = if star == 1: 1.0'f32 elif star == 2: 1.8'f32 else: 3.24'f32
    let adMult = if star == 1: 1.0'f32 elif star == 2: 1.5'f32 else: 2.25'f32

    var cu = CombatUnit(
      alive: true,
      cost: st.cost,
      star: star,
      isFrontline: st.range <= 2.0'f32,
      maxHp: st.hp * hpMult,
      ad: st.damage * adMult,
      armor: st.armor,
      mr: st.magicResist,
      attackSpeed: max(0.35'f32, st.attackSpeed),
      mana: 0.0'f32,
      maxMana: max(25.0'f32, st.maxMana),
      spellPower: 1.0'f32,
      critMult: 1.0'f32,
      targetIdx: -1
    )

    # Item list order is not a position/mechanic. Stable canonical
    # application order also avoids float addition-order discrepancies.
    let itemN = clamp(u.compCount, 0, MaxItemsPerUnit)
    var items = u.components
    for k in 1..<itemN:
      let item = items[k]
      var j = k
      while j > 0 and items[j-1] > item:
        items[j] = items[j-1]
        dec j
      items[j] = item
    for k in 0..<itemN:
      applyItemBonuses(cu, items[k])
    # All initial percentage shields use final item-adjusted HP.
    cu.shield = cu.maxHp * cu.startShieldPct
    cu.hp = cu.maxHp
    cu.mana = min(cu.mana, cu.maxMana * 0.85'f32)
    team[n] = cu
    inc n

    if not seen[u.unitId]:
      seen[u.unitId] = true
      let trs = UnitCatalog[u.unitId].traits
      inc traitCounts[trs[0]]
      inc traitCounts[trs[1]]

  # Bonus de equipe por breakpoints de sinergias ativas (sem alocacao de heap)
  var teamHpBonus = 0.0'f32
  var teamOffBonus = 0.0'f32
  for t in 0..<NumTraits:
    let cnt = traitCounts[t]
    if cnt <= 0: continue
    let td = TraitCatalog[t]
    var tierCur = 0
    for b in 0..<td.bpCount:
      if cnt >= td.breakpoints[b]:
        tierCur = b + 1
    if tierCur > 0:
      if td.bpCount == 1:
        teamHpBonus += 0.05'f32
        teamOffBonus += 0.05'f32
      else:
        teamHpBonus += 0.06'f32 * tierCur.float32
        teamOffBonus += 0.07'f32 * tierCur.float32

  if teamHpBonus > 0.0'f32 or teamOffBonus > 0.0'f32:
    let hpFactor = 1.0'f32 + teamHpBonus
    let offFactor = 1.0'f32 + teamOffBonus
    for i in 0..<n:
      team[i].maxHp *= hpFactor
      team[i].hp = team[i].maxHp
      team[i].shield *= hpFactor
      team[i].ad *= offFactor
      team[i].spellPower *= offFactor

  n

proc pickTarget(enemy: array[MaxCombatUnits, CombatUnit], enemyLen: int): int {.inline.} =
  # Prioriza unidades vivas da frontline com menor HP atual; senao backline com menor HP.
  var bestFront = -1
  var bestFrontHp = 1e30'f32
  var bestBack = -1
  var bestBackHp = 1e30'f32
  for i in 0..<enemyLen:
    if not enemy[i].alive: continue
    let eff = enemy[i].hp + enemy[i].shield
    if enemy[i].isFrontline:
      if eff < bestFrontHp:
        bestFrontHp = eff
        bestFront = i
    else:
      if eff < bestBackHp:
        bestBackHp = eff
        bestBack = i
  if bestFront >= 0: bestFront else: bestBack

proc dealDamage(target: var CombatUnit, amount: float32): float32 {.inline.} =
  var dmg = max(1.0'f32, amount * (1.0'f32 - min(0.45'f32, target.dmgReduce)))
  if target.hasEdgeOfNight and not target.edgeTriggered and target.hp < target.maxHp * 0.60'f32:
    target.edgeTriggered = true
    target.shield += target.maxHp * 0.12'f32
    dmg *= 0.25'f32
  if target.shield > 0.0'f32:
    let absorbed = min(target.shield, dmg)
    target.shield -= absorbed
    dmg -= absorbed
  let actual = min(target.hp, dmg)
  target.hp -= actual
  if target.hp <= 0.0'f32:
    target.hp = 0.0'f32
    target.alive = false
  actual

proc stepTeam(atkTeam: var array[MaxCombatUnits, CombatUnit], atkLen: int,
              defTeam: var array[MaxCombatUnits, CombatUnit], defLen: int,
              rng: var Rng) {.inline.} =
  const baseSpellDmg: array[1..5, float32] = [140.0'f32, 180.0'f32, 230.0'f32, 310.0'f32, 420.0'f32]
  for i in 0..<atkLen:
    if not atkTeam[i].alive: continue
    var tgt = atkTeam[i].targetIdx
    if tgt < 0 or tgt >= defLen or not defTeam[tgt].alive:
      tgt = pickTarget(defTeam, defLen)
      if tgt < 0: return
      atkTeam[i].targetIdx = tgt

    # Regen e burn passivo por tick
    if atkTeam[i].regenPct > 0.0'f32:
      atkTeam[i].hp = min(atkTeam[i].maxHp, atkTeam[i].hp + atkTeam[i].maxHp * atkTeam[i].regenPct * CombatDt)

    # Ataque basico acumulado
    atkTeam[i].atkAcc += min(5.0'f32, atkTeam[i].attackSpeed) * CombatDt
    if atkTeam[i].atkAcc >= 1.0'f32:
      atkTeam[i].atkAcc -= 1.0'f32
      let effArmor = max(0.0'f32, defTeam[tgt].armor * (1.0'f32 - min(0.5'f32, atkTeam[i].armorShred)))
      let physMit = 100.0'f32 / (100.0'f32 + effArmor)
      let jitter = 0.94'f32 + rng.nextFloat().float32 * 0.12'f32
      let rawDmg = atkTeam[i].ad * atkTeam[i].critMult * physMit * jitter
      let dealt = dealDamage(defTeam[tgt], rawDmg)

      if atkTeam[i].lifesteal > 0.0'f32:
        atkTeam[i].hp = min(atkTeam[i].maxHp, atkTeam[i].hp + dealt * atkTeam[i].lifesteal)
      if atkTeam[i].burnDps > 0.0'f32 and defTeam[tgt].alive:
        discard dealDamage(defTeam[tgt], defTeam[tgt].maxHp * atkTeam[i].burnDps * 0.6'f32)

      atkTeam[i].mana += 10.0'f32 + atkTeam[i].shojinMana
      if defTeam[tgt].alive:
        defTeam[tgt].mana += 4.0'f32

      if atkTeam[i].asRamp > 0.0'f32:
        atkTeam[i].attackSpeed = min(5.0'f32, atkTeam[i].attackSpeed * (1.0'f32 + atkTeam[i].asRamp))
      if atkTeam[i].apRamp > 0.0'f32:
        atkTeam[i].spellPower += atkTeam[i].apRamp

    # Cast de habilidade
    if atkTeam[i].mana >= atkTeam[i].maxMana and defTeam[tgt].alive:
      atkTeam[i].mana = 0.0'f32
      let costIdx = clamp(atkTeam[i].cost, 1, 5)
      let starAdMult = if atkTeam[i].star == 1: 1.0'f32 elif atkTeam[i].star == 2: 1.5'f32 else: 2.25'f32
      let effMr = max(0.0'f32, defTeam[tgt].mr * (1.0'f32 - min(0.5'f32, atkTeam[i].mrShred)))
      let magMit = 100.0'f32 / (100.0'f32 + effMr)
      let spellRaw = baseSpellDmg[costIdx] * starAdMult * atkTeam[i].spellPower * magMit

      if atkTeam[i].isFrontline:
        let shieldAmt = (160.0'f32 + 55.0'f32 * costIdx.float32) * starAdMult * atkTeam[i].spellPower
        atkTeam[i].shield += shieldAmt * 0.65'f32
        atkTeam[i].hp = min(atkTeam[i].maxHp, atkTeam[i].hp + shieldAmt * 0.25'f32)
        let dealt = dealDamage(defTeam[tgt], spellRaw * 0.60'f32)
        if atkTeam[i].lifesteal > 0.0'f32:
          atkTeam[i].hp = min(atkTeam[i].maxHp, atkTeam[i].hp + dealt * atkTeam[i].lifesteal)
      else:
        let dealt = dealDamage(defTeam[tgt], spellRaw)
        if atkTeam[i].lifesteal > 0.0'f32:
          atkTeam[i].hp = min(atkTeam[i].maxHp, atkTeam[i].hp + dealt * atkTeam[i].lifesteal)
        # Respingo reduzido em 1 alvo secundario para custos 4/5
        if costIdx >= 4:
          for j in 0..<defLen:
            if j != tgt and defTeam[j].alive:
              discard dealDamage(defTeam[j], spellRaw * 0.40'f32)
              break

proc countAlive(team: array[MaxCombatUnits, CombatUnit], len: int): tuple[cnt: int, hpPct: float32] {.inline.} =
  var maxSum = 0.0'f32
  var curSum = 0.0'f32
  for i in 0..<len:
    maxSum += team[i].maxHp
    if team[i].alive:
      inc result.cnt
      curSum += team[i].hp + team[i].shield
  result.hpPct = if maxSum > 0.0'f32: curSum / maxSum else: 0.0'f32

proc resolveCombatWithInitiative(boardA, boardB: Board, rng: var Rng,
                                 forcedInitiative = -1): CombatResult =
  ## forcedInitiative is private and used only for mirrored regression tests.
  ## The public resolver randomizes the first side from its supplied RNG.
  var teamA: array[MaxCombatUnits, CombatUnit]
  var teamB: array[MaxCombatUnits, CombatUnit]
  let lenA = buildTeam(boardA, teamA)
  let lenB = buildTeam(boardB, teamB)

  if lenA == 0 and lenB == 0:
    return CombatResult(aWon: rng.nextFloat() < 0.5, survivingUnits: 1, durationSec: 0.0'f32)
  if lenA == 0:
    return CombatResult(aWon: false, survivingUnits: max(1, lenB), durationSec: 0.25'f32)
  if lenB == 0:
    return CombatResult(aWon: true, survivingUnits: max(1, lenA), durationSec: 0.25'f32)

  # Alternating ticks alone does not remove initiative bias: attack
  # cadence can always land on the same parity. Randomize the phase
  # once per nonempty combat, preserving deterministic seeded replay.
  let aFirstOdd = if forcedInitiative < 0: rng.nextInt(2) == 0
                  else: forcedInitiative == 1
  var tick = 0
  while tick < MaxCombatTicks:
    inc tick
    if ((tick and 1) == 1) == aFirstOdd:
      stepTeam(teamA, lenA, teamB, lenB, rng)
      stepTeam(teamB, lenB, teamA, lenA, rng)
    else:
      stepTeam(teamB, lenB, teamA, lenA, rng)
      stepTeam(teamA, lenA, teamB, lenB, rng)

    let aStat = countAlive(teamA, lenA)
    let bStat = countAlive(teamB, lenB)
    if aStat.cnt == 0 or bStat.cnt == 0:
      if aStat.cnt > 0:
        return CombatResult(aWon: true, survivingUnits: max(1, aStat.cnt), durationSec: tick.float32 * CombatDt)
      else:
        return CombatResult(aWon: false, survivingUnits: max(1, bStat.cnt), durationSec: tick.float32 * CombatDt)

  # Timeout: decide por unidades vivas, depois fracao de HP restante
  let aStat = countAlive(teamA, lenA)
  let bStat = countAlive(teamB, lenB)
  let aWins =
    if aStat.cnt != bStat.cnt: aStat.cnt > bStat.cnt
    else: aStat.hpPct >= bStat.hpPct
  CombatResult(
    aWon: aWins,
    survivingUnits: max(1, if aWins: aStat.cnt else: bStat.cnt),
    durationSec: MaxCombatTicks.float32 * CombatDt
  )

proc resolveMechanicalCombat*(boardA, boardB: Board, rng: var Rng): CombatResult =
  resolveCombatWithInitiative(boardA, boardB, rng)
