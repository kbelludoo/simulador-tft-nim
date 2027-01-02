## Ranking metrics shared by training reports and blind backtest.
## Equal scores receive half credit in AUC and uniform placement ranks.
import std/[algorithm, math]

type AucEntry* = tuple[score: float64, positive: bool]

proc requireFiniteScore*(score: float64) {.inline.} =
  if classify(score) in {fcNan, fcInf, fcNegInf}:
    raise newException(ValueError, "Score de ranking nao finito")

proc requireFiniteScores*(scores: array[8, float64]) =
  for score in scores: requireFiniteScore(score)

proc placementErrorSum*(scores: array[8, float64],
                        placements: array[8, int]): float64 =
  ## Sum of expected absolute placement errors, averaging tied ranks.
  requireFiniteScores(scores)
  var order = [0, 1, 2, 3, 4, 5, 6, 7]
  for i in 0 .. 6:
    for j in (i + 1) .. 7:
      if scores[order[j]] > scores[order[i]]:
        swap(order[i], order[j])
  var first = 0
  while first < 8:
    var last = first + 1
    while last < 8 and scores[order[last]] == scores[order[first]]:
      inc last
    let count = (last - first).float64
    for pos in first ..< last:
      for rank in first ..< last:
        result += abs((rank + 1).float64 - placements[order[pos]].float64) / count
    first = last

proc rankAuc*(entries: var seq[AucEntry]): float64 =
  ## Exact AUC by ascending average ranks (O(N log N)), ties half credit.
  ## Mutates the input ordering; callers don't reuse its original order.
  # Reject before sorting: NaN violates comparator ordering and can yield
  # arbitrary apparently valid AUC. Inf also indicates invalid prediction.
  for e in entries: requireFiniteScore(e.score)
  entries.sort(proc(a, b: AucEntry): int = cmp(a.score, b.score))
  var rankSumPos, nPos, nNeg = 0.0
  var i = 0
  while i < entries.len:
    var j = i + 1
    while j < entries.len and entries[j].score == entries[i].score:
      inc j
    let avgRank = 0.5 * ((i + 1).float64 + j.float64)
    for k in i ..< j:
      if entries[k].positive:
        rankSumPos += avgRank
        nPos += 1.0
      else:
        nNeg += 1.0
    i = j
  if nPos == 0 or nNeg == 0:
    return 0.5
  (rankSumPos - nPos * (nPos + 1.0) * 0.5) / (nPos * nNeg)
