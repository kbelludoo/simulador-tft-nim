## Test the public mechanical arena entry point without neural weights.
import std/unittest
import ../src/[tft_types,tft_judge,tft_policy,tft_engine,tft_export]

suite "Synthetic arena entry point":
  test "mechanical matches deterministic and placements unique within cap":
    var judges:array[NumPlayers,JudgeFn]
    var policies:array[NumPlayers,PolicyParams]
    for i in 0..<NumPlayers:
      judges[i]=forcaRegraFixa
      policies[i]=defaultPolicy()
    for seed in 1..8:
      let a=simulateArenaMatch(uint64(seed),1,judges,policies,cmMechanical)
      let b=simulateArenaMatch(uint64(seed),1,judges,policies,cmMechanical)
      check toDatasetJson(a)==toDatasetJson(b)
      check a.rounds>=1 and a.rounds<=MaxRounds
      var seen:array[1..NumPlayers,bool]
      for p in a.players:
        check p.placement in 1..NumPlayers
        check not seen[p.placement]
        seen[p.placement]=true
        check p.reward==p.placement
        check p.level in 1..MaxLevel
      let legacy=simulateMatchWithPolicies(uint64(seed),1,forcaRegraFixa,policies)
      let explicitSigmoid=simulateArenaMatch(uint64(seed),1,judges,policies,cmJudgeSigmoid)
      check toDatasetJson(legacy)==toDatasetJson(explicitSigmoid)
