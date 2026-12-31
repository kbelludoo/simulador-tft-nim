## Calculo de sinergias e julgadora plugavel de forca de tabuleiro.

import tft_types

proc starMultiplier*(star: int): float64 {.inline.} =
  case star
  of 1: 1.0
  of 2: 2.6
  of 3: 6.5
  else: 1.0

proc calcTraits*(board: Board): seq[TraitStatus] =
  var seen: array[NumUnits, bool]
  var counts: array[NumTraits, int]

  for u in board.units:
    if u.unitId < 0 or u.unitId >= NumUnits:
      continue
    if not seen[u.unitId]:
      seen[u.unitId] = true
      let t = UnitCatalog[u.unitId].traits
      inc counts[t[0]]
      inc counts[t[1]]

  result = @[]
  for i in 0..<NumTraits:
    let n = counts[i]
    if n <= 0:
      continue
    let td = TraitCatalog[i]
    var tierCur = 0
    for b in 0..<td.bpCount:
      if n >= td.breakpoints[b]:
        tierCur = b + 1
    let style =
      if tierCur == 0: 0
      elif tierCur == td.bpCount: 4
      elif tierCur == 2: 2
      else: 1
    result.add(TraitStatus(
      name: td.name,
      numUnits: n,
      style: style,
      tierCurrent: tierCur,
      tierTotal: td.bpCount
    ))

proc forcaRegraFixa*(board: Board): float64 {.nimcall.} =
  ## Versao inicial da julgadora por regra fixa:
  ## soma de (custo * mult_estrela * (1 + 0.10 * componentes)) + bonus de sinergias ativas.
  var seen: array[NumUnits, bool]
  var counts: array[NumTraits, int]
  var total = 0.0

  for u in board.units:
    if u.unitId < 0 or u.unitId >= NumUnits:
      continue
    let def = UnitCatalog[u.unitId]
    var compBonus = 1.0
    for k in 0..<u.compCount:
      if u.components[k] >= NumComponents:
        compBonus += 0.25
      else:
        compBonus += 0.10
    total += float64(def.cost) * starMultiplier(u.star) * compBonus
    if not seen[u.unitId]:
      seen[u.unitId] = true
      inc counts[def.traits[0]]
      inc counts[def.traits[1]]

  # Bonus de sinergias por breakpoints atingidos
  for i in 0..<NumTraits:
    let n = counts[i]
    if n <= 0:
      continue
    let td = TraitCatalog[i]
    var tierCur = 0
    for b in 0..<td.bpCount:
      if n >= td.breakpoints[b]:
        tierCur = b + 1
    case tierCur
    of 1: total += 1.5
    of 2: total += 4.0
    of 3: total += 8.0
    else: discard

  total
