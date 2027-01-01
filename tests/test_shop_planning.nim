## Regressões da fase de compras usando a implementação privada real.
import std/unittest
include ../src/tft_engine

proc buyer(): Player =
  result = Player(id: 0, hp: 100, gold: 20, level: 2, alive: true)
  for i in 0..<ShopSize: result.shop[i] = -1

suite "Compras com pool esgotado":
  test "carta mais cara esgotada nao impede comprar carta disponivel":
    var pool = initPool()
    let high = CostRange[5][0]
    let low = CostRange[1][0]
    pool.remaining[high] = 0
    var p = buyer()
    p.shop[0] = high
    p.shop[1] = low
    var rng = initRng(42)
    playPlanningPhase(p, pool, rng, 1, forcaRegraFixa, defaultPolicy())
    check p.countOwnedCopies(high) == 0
    check p.countOwnedCopies(low) == 1
    check p.gold == 19
    check pool.remaining[low] == 29
    check p.shop[0] == -1

  test "duplicata da ultima copia nao bloqueia outra compra":
    var pool = initPool()
    let high = CostRange[5][0]
    let low = CostRange[1][0]
    pool.remaining[high] = 1
    var p = buyer()
    p.shop[0] = high
    p.shop[1] = high
    p.shop[2] = low
    var rng = initRng(43)
    playPlanningPhase(p, pool, rng, 1, forcaRegraFixa, defaultPolicy())
    check p.countOwnedCopies(high) == 1
    check p.countOwnedCopies(low) == 1
    check p.gold == 14
    check pool.remaining[high] == 0
    check pool.remaining[low] == 29
    check p.shop == [-1, -1, -1, -1, -1]

  test "loja totalmente esgotada nao gasta ouro nem cria instancias":
    var pool = initPool()
    let high = CostRange[5][0]
    pool.remaining[high] = 0
    var p = buyer()
    for i in 0..<ShopSize: p.shop[i] = high
    var rng = initRng(44)
    playPlanningPhase(p, pool, rng, 1, forcaRegraFixa, defaultPolicy())
    check p.gold == 20
    check p.board.len + p.bench.len == 0
    check p.shop == [-1, -1, -1, -1, -1]
