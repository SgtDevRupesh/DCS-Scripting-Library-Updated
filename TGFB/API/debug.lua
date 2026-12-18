---@meta tgfb.debug
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- require("tgfb.debug")  ->  throwaway in-mission benchmarks / diagnostics.
--
-- Source of truth: src/Modules/DEBUG/spawn.cpp (luaopen_tgfb_debug).
--
-- test / test2 / test3 are the benchmarks: each runs the SAME chain n times --
--     Group.getByName(name):getUnit(1):getPoint()
-- -- through a different layer, so the three paths can be compared against the
-- same loop written in plain Lua. The checksum (sum of x+y+z over all
-- iterations) is there to prove both sides really did the same work.
--
-- events / timers are the live testers: they arm something inside the mission
-- and keep running until switched off (or until the mission ends).
--
-- This module is NOT opened by require("tgfb"); pull it in explicitly.
-- ---------------------------------------------------------------------------

---@class TGFB.DebugModule
local dbg = {}

---The C++ wrapper path (Direct pinned functions + the class-name alias cache).
---@param iterations? integer  default 10000, clamped to >= 1
---@param Test_gp string  name of a group that exists
---@return number seconds
---@return number checksum
function dbg.test(iterations, Test_gp) end

---The 'dirty' variant: the same chain resolved through the Lua layers with
---plain sol2 on every step -- global and field lookups plus a fresh
---protected_function per call. What every wrapper call paid before Direct.
---@param iterations? integer  default 10000
---@param Test_gp string
---@return number seconds
---@return number checksum
function dbg.test2(iterations, Test_gp) end

---The profiler: hand-rolled stack ops, with the clock running ONLY around the
---lua_pcall into each engine function -- isolating the DCS engine compute time
---that Lua and C++ pay identically.
---
---From the result: Lua glue = lua_total - engine; wrapper glue = test() - engine.
---@param iterations? integer  default 10000
---@param Test_gp string
---@return TGFB.Debug.Profile
function dbg.test3(iterations, Test_gp) end

---@class TGFB.Debug.Profile
---@field seconds number      wall time of the whole loop
---@field getByName number    time inside Group.getByName
---@field getUnit number      time inside Group:getUnit
---@field getPoint number     time inside Unit:getPoint
---@field engine number       the three above; an UPPER bound (pcall frame + timer pair included)
---@field glue number         seconds - engine, this loop's own minimal C++ glue
---@field clock_total number  timing overhead baked into `engine` -- subtract it for the true engine floor
---@field checksum number

---Event probe: registers a world::Event_handler for EVERY event the wrapper
---has a payload struct for, and trigger.action.outText's each one as it fires
---with its name, numeric id, model time, how many of that id have been seen and
---the running total. Also mirrored into dcs.log, since outText scrolls away.
---
---Doubles as a regression test of the wrapper's event layer: all 60 payload
---constructors run against whatever the engine actually sends.
---
---Auto-stops on S_EVENT_MISSION_END (Event_handler does that itself).
---
---    dbg.events()        -- arm, 10s display time
---    dbg.events(true, 5) -- arm, 5s display time
---    dbg.events(false)   -- stop
---
---@param enable? boolean      default true; false unregisters the handler
---@param displayTime? number  outText seconds, default 10, clamped to >= 1
---@return boolean on
function dbg.events(enable, displayTime) end

---Timer stress test: starts THREE schedules on the same interval, each shouting
---through trigger.action.outText with its own tick counter, so the backends of
---the C++ timer_function system can be watched running side by side:
---
---  * `DCS`          scope-owned, DCS backend -- model time, on the sim thread
---                   (pauses with the sim, follows time acceleration)
---  * `C++`          scope-owned, fully C++ backend -- real-time worker thread
---  * `DETACHED/...` fire-and-forget, owned by the timer registry rather than
---                   by any scope; C++ backend, or DCS when detached_dcs is true
---
---WARNING -- the point of the test: the two C++-backend schedules call the DCS
---API from their worker threads, which timer.hpp tells you not to do. The gate
---they hold serialises them against other timer callbacks, but DCS knows
---nothing about it, so nothing stops the sim thread running Lua at the same
---moment. Provoking that is why this exists; production loops that need the DCS
---API use the DCS backend.
---
---Calling it again restarts all three with the new settings; everything stops
---on its own when the mission ends.
---
---    dbg.timers(5, 10)        -- 10 messages each, 5s apart
---    dbg.timers(0.05)         -- hammer it, forever
---    dbg.timers(1, 0, true)   -- the detached one on the DCS backend instead
---    dbg.timers(0)            -- stop all three
---
---@param interval? number      seconds between ticks, default 5; <= 0 stops
---@param ticks? integer        stop each schedule after this many, default 0 = forever
---@param detached_dcs? boolean put the detached schedule on the DCS backend, default false
---@return boolean on
function dbg.timers(interval, ticks, detached_dcs) end

---Present for symmetry with every other module, and does nothing on purpose:
---there is no OG debug module, so there is no global for it to go back to. Use
---the returned table.
---@return TGFB.DebugModule self
function dbg.setup() end

return dbg
