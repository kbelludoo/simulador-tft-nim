## Synthetic-only mechanical combat regressions: no model weights or cache.
import std/[unittest, math]
include "../src/tft_combat.nim"

proc unit(id: int, star=1, items: array[3,int]=[-1,-1,-1], n=0): UnitInstance =
  UnitInstance(unitId:id, star:star, components:items, compCount:n)
proc one(id: int, items: array[3,int]=[-1,-1,-1], n=0): Board =
  Board(level:1, units: @[unit(id,items=items,n=n)])

suite "Offline mechanical combat invariants":
  test "public initiative is seeded and mirrors under opposite initiative":
    var mirrored, timeoutTies = 0
    for id in 0..<NumUnits:
      let a=one(id)
      let b=one((id+1) mod NumUnits)
      for seed in 1..32:
        var control=initRng(uint64(seed))
        let first=control.nextInt(2)==0
        var ra=control;var rb=control;var publicRng=initRng(uint64(seed))
        let x=resolveCombatWithInitiative(a,b,ra,ord(first))
        let y=resolveCombatWithInitiative(b,a,rb,ord(not first))
        let z=resolveMechanicalCombat(a,b,publicRng)
        check z==x
        check publicRng.s==ra.s
        check x.survivingUnits==y.survivingUnits
        check x.durationSec==y.durationSec
        check ra.s==rb.s
        if x.aWon!=y.aWon:
          inc mirrored
        else:
          # Existing timeout exact tie chooses A; deliberately not changed.
          check x.aWon and x.durationSec==45
          inc timeoutTies
    check mirrored>0
    echo "  mirrored=",mirrored," timeout_tie_exceptions=",timeoutTies

  test "identical unit matches no longer lock one initiative for individual champions":
    var balanced, timeoutOnly, totalA, minA, maxA=0
    minA=128
    for id in 0..<NumUnits:
      let b=one(id)
      var wins,timeouts=0
      for seed in 1..128:
        var r=initRng(uint64(seed))
        let q=resolveMechanicalCombat(b,b,r)
        check q.durationSec>0 and q.durationSec<=45
        check q.survivingUnits==1
        if q.aWon:inc wins
        if q.durationSec==45:inc timeouts
      totalA+=wins
      if wins in 32..96:
        inc balanced;minA=min(minA,wins);maxA=max(maxA,wins)
      else:
        # Only legacy timeout-tie behaviour may remain deterministic.
        check timeouts==128
        inc timeoutOnly
        echo "  existing timeout-only exception unit=",id," wins=",wins
    check balanced+timeoutOnly==NumUnits
    check balanced>=NumUnits-1
    echo "  balanced=",balanced," timeout_only=",timeoutOnly," min/max=",minA,"/",maxA," A_wins=",totalA,"/",NumUnits*128

  test "document legacy exact timeout tie not addressed by initiative patch":
    # Current catalog unit 87 has zero base AD. Verify a concrete
    # equal-HP/count cutoff; draw semantics remain a separate design issue.
    let b=one(87)
    var aTeam,bTeam:array[MaxCombatUnits,CombatUnit]
    check buildTeam(b,aTeam)==1 and buildTeam(b,bTeam)==1
    var rng=initRng(1)
    let aFirstOdd=rng.nextInt(2)==0
    for tick in 1..MaxCombatTicks:
      if ((tick and 1)==1)==aFirstOdd:
        stepTeam(aTeam,1,bTeam,1,rng);stepTeam(bTeam,1,aTeam,1,rng)
      else:
        stepTeam(bTeam,1,aTeam,1,rng);stepTeam(aTeam,1,bTeam,1,rng)
    let a=countAlive(aTeam,1);let z=countAlive(bTeam,1)
    check a.cnt==1 and z.cnt==1 and a.hpPct==z.hpPct
    var original=initRng(1)
    let q=resolveMechanicalCombat(b,b,original)
    check q.durationSec==45 and q.aWon

  test "all item permutations produce same final HP and percentage shields":
    var expected,got:array[MaxCombatUnits,CombatUnit]
    let permutations = [[10,12,14],[10,14,12],[12,10,14],[12,14,10],[14,10,12],[14,12,10]]
    check buildTeam(one(0,permutations[0],3),expected)==1
    check abs(expected[0].shield - expected[0].maxHp*0.38'f32)<0.001
    for items in permutations:
      check buildTeam(one(0,items,3),got)==1
      check got[0]==expected[0]

  test "catalog builds stay finite and combat capped without occupancy claims":
    var team:array[MaxCombatUnits,CombatUnit]
    for id in 0..<NumUnits:
      check UnitCatalog[id].id==id
      check UnitCatalog[id].cost==UnitStatsCatalog[id].cost
      for star in 1..3:
        for item in 0..<NumItems:
          let b=Board(level:1,units: @[unit(id,star,[item,item,item],3)])
          check buildTeam(b,team)==1
          for x in [team[0].hp,team[0].maxHp,team[0].shield,team[0].ad,
                    team[0].armor,team[0].mr,team[0].attackSpeed,team[0].maxMana]:
            check classify(x) notin {fcNan,fcInf,fcNegInf}
          check team[0].hp>0 and team[0].hp==team[0].maxHp and team[0].shield>=0
    var oversized=Board(level:10)
    for i in 0..12:oversized.units.add unit(i)
    check buildTeam(oversized,team)==MaxCombatUnits
    check buildTeam(Board(units: @[unit(-1),unit(NumUnits)]),team)==0
