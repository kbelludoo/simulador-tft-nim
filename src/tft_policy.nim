## Politica parametrizada de decisao para auto-jogo (compra, economia, nivel e reroll).

import std/[json, math]
import tft_rng

type
  PolicyParams* = object
    wCost*: float64
    wPair*: float64
    wStar2*: float64
    wStar3*: float64
    wJudgeDelta*: float64
    wFillBoard*: float64
    reserveGold*: float64
    panicHp*: float64
    levelShift*: float64
    lateLevelGold*: float64
    rerollGold*: float64
    rerollPanicHp*: float64
    maxRerolls*: float64
    minBuyGold*: float64

proc defaultPolicy*(): PolicyParams =
  PolicyParams(
    wCost: 1.15,
    wPair: 3.0,
    wStar2: 12.0,
    wStar3: 20.0,
    wJudgeDelta: 0.8,
    wFillBoard: 4.0,
    reserveGold: 40.0,
    panicHp: 30.0,
    levelShift: 0.0,
    lateLevelGold: 58.0,
    rerollGold: 50.0,
    rerollPanicHp: 35.0,
    maxRerolls: 1.0,
    minBuyGold: 10.0
  )

proc clampPolicy*(p: var PolicyParams) =
  p.wCost = clamp(p.wCost, 0.1, 8.0)
  p.wPair = clamp(p.wPair, 0.0, 15.0)
  p.wStar2 = clamp(p.wStar2, 1.0, 40.0)
  p.wStar3 = clamp(p.wStar3, 2.0, 60.0)
  p.wJudgeDelta = clamp(p.wJudgeDelta, 0.0, 10.0)
  p.wFillBoard = clamp(p.wFillBoard, 0.0, 20.0)
  p.reserveGold = clamp(p.reserveGold, 0.0, 60.0)
  p.panicHp = clamp(p.panicHp, 10.0, 65.0)
  p.levelShift = clamp(p.levelShift, -6.0, 6.0)
  p.lateLevelGold = clamp(p.lateLevelGold, 20.0, 80.0)
  p.rerollGold = clamp(p.rerollGold, 10.0, 80.0)
  p.rerollPanicHp = clamp(p.rerollPanicHp, 10.0, 70.0)
  p.maxRerolls = clamp(p.maxRerolls, 0.0, 5.0)
  p.minBuyGold = clamp(p.minBuyGold, 0.0, 40.0)

proc gauss(rng: var Rng): float64 {.inline.} =
  let u1 = max(rng.nextFloat(), 1e-12)
  let u2 = rng.nextFloat()
  sqrt(-2.0 * ln(u1)) * cos(2.0 * PI * u2)

proc mutatePolicy*(base: PolicyParams, sigma: float64, rng: var Rng): PolicyParams =
  result = base
  result.wCost += gauss(rng) * 0.45 * sigma
  result.wPair += gauss(rng) * 1.5 * sigma
  result.wStar2 += gauss(rng) * 3.5 * sigma
  result.wStar3 += gauss(rng) * 5.0 * sigma
  result.wJudgeDelta += gauss(rng) * 0.8 * sigma
  result.wFillBoard += gauss(rng) * 1.8 * sigma
  result.reserveGold += gauss(rng) * 8.0 * sigma
  result.panicHp += gauss(rng) * 6.0 * sigma
  result.levelShift += gauss(rng) * 1.8 * sigma
  result.lateLevelGold += gauss(rng) * 8.0 * sigma
  result.rerollGold += gauss(rng) * 8.0 * sigma
  result.rerollPanicHp += gauss(rng) * 6.0 * sigma
  result.maxRerolls += gauss(rng) * 0.7 * sigma
  result.minBuyGold += gauss(rng) * 5.0 * sigma
  clampPolicy(result)

proc savePolicy*(p: PolicyParams, path: string) =
  let j = %*{
    "wCost": p.wCost,
    "wPair": p.wPair,
    "wStar2": p.wStar2,
    "wStar3": p.wStar3,
    "wJudgeDelta": p.wJudgeDelta,
    "wFillBoard": p.wFillBoard,
    "reserveGold": p.reserveGold,
    "panicHp": p.panicHp,
    "levelShift": p.levelShift,
    "lateLevelGold": p.lateLevelGold,
    "rerollGold": p.rerollGold,
    "rerollPanicHp": p.rerollPanicHp,
    "maxRerolls": p.maxRerolls,
    "minBuyGold": p.minBuyGold
  }
  writeFile(path, j.pretty() & "\n")

proc loadPolicy*(path: string): PolicyParams =
  let j = parseJson(readFile(path))
  result = defaultPolicy()
  result.wCost = j.getOrDefault("wCost").getFloat(result.wCost)
  result.wPair = j.getOrDefault("wPair").getFloat(result.wPair)
  result.wStar2 = j.getOrDefault("wStar2").getFloat(result.wStar2)
  result.wStar3 = j.getOrDefault("wStar3").getFloat(result.wStar3)
  result.wJudgeDelta = j.getOrDefault("wJudgeDelta").getFloat(result.wJudgeDelta)
  result.wFillBoard = j.getOrDefault("wFillBoard").getFloat(result.wFillBoard)
  result.reserveGold = j.getOrDefault("reserveGold").getFloat(result.reserveGold)
  result.panicHp = j.getOrDefault("panicHp").getFloat(result.panicHp)
  result.levelShift = j.getOrDefault("levelShift").getFloat(result.levelShift)
  result.lateLevelGold = j.getOrDefault("lateLevelGold").getFloat(result.lateLevelGold)
  result.rerollGold = j.getOrDefault("rerollGold").getFloat(result.rerollGold)
  result.rerollPanicHp = j.getOrDefault("rerollPanicHp").getFloat(result.rerollPanicHp)
  result.maxRerolls = j.getOrDefault("maxRerolls").getFloat(result.maxRerolls)
  result.minBuyGold = j.getOrDefault("minBuyGold").getFloat(result.minBuyGold)
  clampPolicy(result)
