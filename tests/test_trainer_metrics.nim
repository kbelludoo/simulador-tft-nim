## Synthetic evaluation fixtures: import the actual trainer path, no training.
import std/unittest
when defined(gpuTrainerTestInclude):
  include "../treino/treinar_gpu.nim"
elif defined(trainerTestInclude):
  include "../treino/treinar.nim"
else:
  {.error: "compile with -d:trainerTestInclude or -d:gpuTrainerTestInclude".}

proc makeLobby(reverse = false): Lobby =
  for i in 0 .. 7:
    result[i] = Codificado(placement: (if reverse: 8-i else: i+1), nivel: 5+i mod 2)

proc bruteAuc(entries: openArray[AucEntry]): float64 =
  var wins, np, nn = 0.0
  for p in entries:
    if p.positive:
      np += 1.0
      for n in entries:
        if not n.positive:
          if p.score > n.score: wins += 1.0
          elif p.score == n.score: wins += 0.5
    else: nn += 1.0
  if np == 0.0 or nn == 0.0: return 0.5
  wins / (np * nn)

suite "Trainer ranking metrics":
  test "all ties are independent of slot order":
    let scores = @[default(array[8, float64])]
    let a = avaliar(scores, @[makeLobby()])
    let b = avaliar(scores, @[makeLobby(true)])
    check a.paresAcerto == 0.5 and b.paresAcerto == 0.5
    check a.maeColocacao == 2.625 and b.maeColocacao == 2.625
    check a.aucTop4 == 0.5 and b.aucTop4 == 0.5
    check a.paresMesmoNivel == b.paresMesmoNivel

  test "partial ties preserve metrics under joint slot permutation":
    let source = makeLobby()
    let scores: array[8, float64] = [8.0,8.0,6.0,4.0,4.0,4.0,2.0,1.0]
    let perm = [7,2,5,0,6,1,4,3]
    var shifted: Lobby
    var s0, s1, aux: array[8, float64]
    for i in 0 .. 7:
      aux[i] = float64(i mod 3)
    for i, j in perm:
      shifted[i] = source[j]
      s0[i] = scores[j]
      s1[i] = aux[j]
    let a = avaliar(@[scores], @[source], forcasTop4 = @[aux])
    let b = avaliar(@[s0], @[shifted], forcasTop4 = @[s1])
    check a.paresAcerto == b.paresAcerto
    check a.paresMesmoNivel == b.paresMesmoNivel
    check abs(a.maeColocacao - b.maeColocacao) < 1e-12
    check a.aucTop4 == b.aucTop4

  test "separate top4 head and pair-only validation retain stopping metric":
    let scores: array[8, float64] = [8.0,7.0,6.0,5.0,4.0,3.0,2.0,1.0]
    let aux: array[8, float64] = [1.0,2.0,3.0,4.0,5.0,6.0,7.0,8.0]
    let base = avaliar(@[scores], @[makeLobby()])
    let mixed = avaliar(@[scores], @[makeLobby()], forcasTop4 = @[aux])
    let fast = avaliar(@[scores], @[makeLobby()], relatorio = false)
    check base.aucTop4 == 1.0
    check mixed.aucTop4 == 0.0
    check mixed.maeColocacao == 0.0
    check mixed.paresAcerto == 1.0 and fast.paresAcerto == 1.0
    check mixed.paresMesmoNivel == fast.paresMesmoNivel
    check mixed.nParesMesmoNivel == fast.nParesMesmoNivel

  test "AUC tie oracle and exact equivalence to brute force":
    var tiny: seq[AucEntry] = @[(1.0,true),(2.0,true),(0.0,false),(1.0,false)]
    check rankAuc(tiny) == 0.875
    for seed in 0 ..< 100:
      var entries: seq[AucEntry]
      for i in 0 ..< 31:
        entries.add((score: float64((i*17 + seed*11 + i*seed) mod 9),
                     positive: (i+seed) mod 3 != 0))
      let expected = bruteAuc(entries)
      check abs(rankAuc(entries) - expected) < 1e-12

  test "large balanced tied groups stay exact without quadratic comparisons":
    var entries = newSeq[AucEntry](176000)
    for i in 0 ..< entries.len:
      entries[i] = (score: (i div 2 mod 257).float64, positive: i mod 2 == 0)
    check abs(rankAuc(entries) - 0.5) < 1e-12

  test "empty reports and mismatched shapes":
    let empty = avaliar(@[], @[])
    check empty.paresAcerto == 0.0 and empty.maeColocacao == 0.0
    check empty.aucTop4 == 0.5
    expect ValueError:
      discard avaliar(@[], @[makeLobby()])

  test "nonfinite predictions fail closed in both report and checkpoint paths":
    let lobby = @[makeLobby()]
    let finiteScores = [8.0,7.0,6.0,5.0,4.0,3.0,2.0,1.0]
    for invalid in [NaN, Inf, NegInf]:
      for slot in 0..7:
        var bad = finiteScores
        bad[slot] = invalid
        expect ValueError:
          discard avaliar(@[bad], lobby)
        expect ValueError:
          discard avaliar(@[bad], lobby, relatorio = false)
        expect ValueError:
          discard avaliar(@[finiteScores], lobby, forcasTop4 = @[bad])
        expect ValueError:
          discard placementErrorSum(bad,[1,2,3,4,5,6,7,8])
      for order in 0..1:
        var entries: seq[AucEntry] = if order == 0:
          @[(invalid,true),(0.0,false)] else: @[(0.0,false),(invalid,true)]
        expect ValueError:
          discard rankAuc(entries)
