## PRNG deterministico de 64 bits (SplitMix64 + Xoshiro256**).

type
  Rng* = object
    s*: array[4, uint64]

proc rotl(x: uint64, k: int): uint64 {.inline.} =
  (x shl k) or (x shr (64 - k))

proc splitMix64(state: var uint64): uint64 {.inline.} =
  state = state + 0x9E3779B97F4A7C15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc initRng*(seed: uint64): Rng =
  var st = seed
  result.s[0] = splitMix64(st)
  result.s[1] = splitMix64(st)
  result.s[2] = splitMix64(st)
  result.s[3] = splitMix64(st)
  if (result.s[0] or result.s[1] or result.s[2] or result.s[3]) == 0'u64:
    result.s[0] = 0x9E3779B97F4A7C15'u64

proc nextU64*(r: var Rng): uint64 {.inline.} =
  let res = rotl(r.s[1] * 5'u64, 7) * 9'u64
  let t = r.s[1] shl 17
  r.s[2] = r.s[2] xor r.s[0]
  r.s[3] = r.s[3] xor r.s[1]
  r.s[1] = r.s[1] xor r.s[2]
  r.s[0] = r.s[0] xor r.s[3]
  r.s[2] = r.s[2] xor t
  r.s[3] = rotl(r.s[3], 45)
  res

proc nextInt*(r: var Rng, maxExclusive: int): int {.inline.} =
  if maxExclusive <= 1:
    return 0
  int(r.nextU64() mod uint64(maxExclusive))

proc nextFloat*(r: var Rng): float64 {.inline.} =
  float64(r.nextU64() shr 11) * (1.0 / float64(1'u64 shl 53))
