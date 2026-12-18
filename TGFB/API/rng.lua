---@meta tgfb.rng
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- require("tgfb.rng")  ->  the randomness module.
--
-- Source of truth: src/Modules/RNG_Generator/spawn.cpp (luaopen_tgfb_rng) and
-- src/Modules/RNG_Generator/RNG.hpp.
--
--     local rng = require("tgfb.rng")
--
--     rng(0, 90)            -- float, the same call as rng.Get(0, 90)
--     rng.Int(1, 6)         -- integer
--     rng.Chance(35)        -- true 35% of the time
--     rng.Pick(list)        -- value, index
--     rng.Shuffle(list)     -- in place, the table back
--
--     local seeded = rng.Generator(2026)   -- a stream of its own
--
-- TWO STREAMS, and the difference is the whole point:
--
--   * The free functions roll on the SHARED stream -- the same generator every
--     native draw uses (Utils.Math.RNG / random_per, Table.Get_rand_key, Spline
--     sampling, the spawn system). Seeding it is only reproducible for as long
--     as nothing else draws, and everything else does.
--   * `rng.Generator(seed)` is a stream of its own. Two built from one seed
--     hand back the same sequence whatever the mission does in between, which
--     is what a repeatable run wants.
--
-- No global, and `setup()` does nothing on purpose: the OG rolled math.random
-- inline and never had an RNG module, so there is no OG place to go back to.
-- It exists so anything walking the modules calling setup() finds one.
--
-- The module touches no DCS API, so unlike every other module it also opens in
-- the GUI / hook state.
-- ---------------------------------------------------------------------------

--#region a stream

---A generator with its own engine and its own seed. Reproducible: the sequence
---depends on the seed and on nothing else that happens in the mission.
---@class TGFB.RNG.Generator
local Generator = {}

---A float.
---
---     :Get()        -- [0, 1)
---     :Get(a)       -- [0, a]
---     :Get(a, b)    -- [a, b]
---@param a? number
---@param b? number
---@return number
function Generator:Get(a, b) end

---An integer.
---
---     :Int()        -- [0, 2^53-1], the whole range a Lua number holds exactly
---     :Int(a)       -- [1, a], math.random's own convention
---     :Int(a, b)    -- [a, b]
---@param a? number
---@param b? number
---@return integer
function Generator:Int(a, b) end

---A normal (Gaussian) draw.
---@param mean number
---@param stddev number
---@return number
function Generator:Normal(mean, stddev) end

---Half open on purpose, as the OG percentage rolls were: `Chance(0)` never
---fires, `Chance(100)` always does.
---@param percent number  0..100
---@return boolean
function Generator:Chance(percent) end

---@return boolean
function Generator:Coin() end

---Either -1 or 1.
---@return integer
function Generator:Sign() end

---One entry. A LIST is drawn by index; a keyed table is walked and the real
---key comes back second.
---@generic K, V
---@param tbl table<K, V>
---@return V|nil value  nil when tbl is not a table, or is empty
---@return K|nil key
function Generator:Pick(tbl) end

---Fisher-Yates over the ARRAY part, in place -- keyed entries are left alone,
---a hash table having no order to shuffle. Hands the table back, so it chains.
---@generic T: table
---@param tbl T
---@return T
function Generator:Shuffle(tbl) end

---Jump the stream to a new seed. With no argument it takes a fresh entropy
---seed. Either way the seed it now runs on comes back, so it can be logged and
---replayed.
---@param seed? number
---@return number seed
function Generator:Reseed(seed) end

---The seed this stream is running on.
---@return number
function Generator:Seed() end

--#endregion

--#region the module

---The RNG module. Calling the table itself is `Get`:
---
---     rng(0, 90) == rng.Get(0, 90)
---@class TGFB.RNGModule
---@field Generator TGFB.RNG.GeneratorLib
---@overload fun(a?: number, b?: number): number
local rng = {}

---Build a stream of its own -- and the Generator metatable itself, so
---`getmetatable(g) == rng.Generator` answers.
---
---     local seeded = rng.Generator(2026)   -- reproducible
---     local loose  = rng.Generator()       -- seeded from entropy
---@class TGFB.RNG.GeneratorLib : TGFB.RNG.Generator
---@overload fun(seed?: number): TGFB.RNG.Generator
local Generator_lib = Generator

---A float off the SHARED stream. See `TGFB.RNG.Generator:Get`.
---@param a? number
---@param b? number
---@return number
function rng.Get(a, b) end

---An integer off the shared stream. See `TGFB.RNG.Generator:Int`.
---@param a? number
---@param b? number
---@return integer
function rng.Int(a, b) end

---@param mean number
---@param stddev number
---@return number
function rng.Normal(mean, stddev) end

---True `percent` of the time. Half open: 0 never, 100 always.
---@param percent number  0..100
---@return boolean
function rng.Chance(percent) end

---@return boolean
function rng.Coin() end

---Either -1 or 1.
---@return integer
function rng.Sign() end

---One entry: value, then the index (a list) or the key (a keyed table).
---
---`Utils.Table.Get_rand_key` is the OG-parity twin of this and always rolls on
---the shared stream; this one is the same two returns off a stream you can
---seed, and it draws a list BY INDEX instead of walking it.
---@generic K, V
---@param tbl table<K, V>
---@return V|nil value
---@return K|nil key
function rng.Pick(tbl) end

---Shuffle the array part in place; the table comes back.
---@generic T: table
---@param tbl T
---@return T
function rng.Shuffle(tbl) end

---Reseed the SHARED stream -- which everything else in the DLL draws from, so
---a run that has to repeat wants its own `rng.Generator` instead.
---@param seed? number  absent = a fresh entropy seed
---@return number seed
function rng.Reseed(seed) end

---What the shared stream is running on.
---@return number
function rng.Seed() end

---A fresh seed without touching any stream: wall and monotonic clocks, thread
---id, a stack address and a call counter, stirred through splitmix64.
---@return number
function rng.Entropy_seed() end

---Does nothing but hand the module back -- there is no OG global for RNG.
---@return TGFB.RNGModule self
function rng.setup() end

--#endregion

return rng
