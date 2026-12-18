---@meta
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- Utils.Log -- the DLL's log verbosity, from Lua.
--
-- Source of truth: src/Modules/DCS_Wrapping/Global/core/Logging_lua.cpp
-- (DCS_WRAPPER::Logging::Lua::Install), and Logging.hpp for the levels
-- themselves.
--
-- There is no require() for this: it hangs off the toolbox, so it is there as
-- soon as Utils is, and the root module carries the SAME table as TGFB.Log.
--
--     local Utils = require("tgfb.Utils")
--     Utils.Log.Level = "DEBUG"
--
-- ---------------------------------------------------------------------------
-- One threshold, four levels
-- ---------------------------------------------------------------------------
-- Every line the DLL writes carries the level it belongs to, and `Level` is
-- the single threshold they are all tested against. The order is
-- loudest-first, and a threshold lets through everything at or after it, so
-- each setting is a superset of the ones under it:
--
--   DEBUG    everything that happens -- what env.mission parsed, group by
--            group; every spawn placement attempt; every culling decision;
--            which module opened when. Tens of thousands of lines on a real
--            .miz, and that is the point of it.
--   EXTRA    the developer-facing half: module banners, routine warnings,
--            fallbacks taken, .miz problems that do not affect a running
--            mission.
--   Normal   the standard log -- what a running server wants.   <- default
--   Limited  errors and critical warnings only.
--
-- The default is set at BUILD time (`cmake -B build -DTGFB_LOG_LEVEL=DEBUG`),
-- so this is what a mission uses to move it afterwards. It is process-wide:
-- one setting covers every Lua state the DLL is loaded into, and a change is
-- announced in the log whichever direction it went.
--
-- ---------------------------------------------------------------------------
-- Logging FROM Lua
-- ---------------------------------------------------------------------------
-- `info` / `warning` / `error` put a mission script's own lines through the
-- same threshold as the DLL's, which is what makes turning the level down
-- quieten the whole stack rather than half of it. They land in dcs.log beside
-- the DLL's own lines, tagged `[DLL][Lua]`.
--
--     Utils.Log.info("wave 3 launched")                        -- Normal
--     Utils.Log.info("picked LZ " .. n, Utils.Log.LEVEL.DEBUG) -- only at DEBUG
--
-- ---------------------------------------------------------------------------

---The four levels, under their C++ spellings. `Level` and every log call take
---one of these, its number, or the name as a string ("debug" is fine too).
---@class TGFB.Log.LEVEL
---@field DEBUG integer    0 -- everything
---@field EXTRA integer    1 -- developer-facing, plus Normal and Limited
---@field Normal integer   2 -- the standard log, plus Limited
---@field Limited integer  3 -- errors and critical warnings only
local LEVEL = {}

---@alias TGFB.Log.LevelArg
---| integer  # 0..3, i.e. one of Utils.Log.LEVEL
---| string   # "DEBUG" | "EXTRA" | "Normal" | "Limited", any casing

---@class TGFB.Log
---@field LEVEL TGFB.Log.LEVEL
---@field Level integer  READ: the current threshold as a number. WRITE: moves it -- takes a TGFB.Log.LevelArg, and an unusable value is refused with a warning and leaves the threshold alone.
---@field Level_name string  read-only: the current threshold as "DEBUG" / "EXTRA" / "Normal" / "Limited"
local Log = {}

---The current threshold, as a number.
---@return integer level
function Log.Get() end

---Moves the threshold. Same argument as writing `Log.Level`, but it hands back
---the level it actually landed on -- so a caller that passed something
---unusable can see that nothing moved.
---@param level TGFB.Log.LevelArg
---@return integer level  what the threshold IS now
function Log.Set(level) end

---Writes an info line into dcs.log, under the same threshold the DLL's own
---lines are tested against.
---@param message string
---@param level? TGFB.Log.LevelArg  the level this line belongs to (default Normal)
function Log.info(message, level) end

---As `info`, at warning severity.
---@param message string
---@param level? TGFB.Log.LevelArg  the level this line belongs to (default Normal)
function Log.warning(message, level) end

---As `info`, at error severity -- and it carries a Lua traceback naming the
---caller, like every error the DLL raises. Defaults to Normal rather than
---Limited: a mission's own errors are not the DLL's critical ones.
---@param message string
---@param level? TGFB.Log.LevelArg  the level this line belongs to (default Normal)
function Log.error(message, level) end
