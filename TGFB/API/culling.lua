---@meta
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- Utils.Culling -- the AI culling system.
--
-- Source of truth: src/Modules/Tools/modules/AI/Culling/
--   include/Culling.hpp        the enums, Config, the record, the System
--   Spawn.cpp                  Utils.Culling (Lua::Install_culling)
--   Translation.cpp            the CULL_* methods on the DCS classes
--   Culling.cpp                Start / Stop, the tick, the events
--   Overloading.cpp            what a patched DCS method answers for a ghost
--   Overload_install.cpp       the class table patch itself, and Probe
--   Culled_Object/Object/      cull / restore / ranges / route simulation
--   System/                    registration, lookups, pinning, locations
-- and Tools/spawn_tools.cpp, which plants the CULL_* methods on the classes.
--
-- There is no require() for this: it hangs off the toolbox, so it is there as
-- soon as Utils is.
--
--     local Utils = require("tgfb.Utils")
--     Utils.Culling.Start{ Tick = 2, Budget = 4 }
--
-- ---------------------------------------------------------------------------
-- What it does, and why almost none of it is in this file
-- ---------------------------------------------------------------------------
-- Culling DESPAWNS what nobody is near and puts it back when someone gets
-- close. The part that matters to a mission script is that this is invisible:
-- loading the toolbox patches the DCS class tables, so a culled unit goes on
-- answering getPoint / getName / isExist / getUnits out of a snapshot, and a
-- script keeps writing plain DCS Lua.
--
--     local u = Unit.getByName("tank-1")
--     u:getPoint()        -- the remembered position while it is culled
--     u:isExist()         -- true: culled is not dead
--
-- Controller calls on a culled group -- setTask, pushTask, setOption,
-- setCommand, ... -- are buffered and replayed on the group when it comes
-- back, so tasking a group you cannot see works too.
--
-- So there is no API to learn for the normal case. What is below is the
-- control surface for the things the system cannot work out on its own --
-- pin this convoy live, this site needs a wider radius -- plus the CULL_*
-- methods that land on the DCS classes themselves.
--
-- Culling OUT is per unit: one truck leaves a standing group without the rest
-- noticing. Bringing units IN always rebuilds the group, because DCS cannot add
-- a unit to a group that is already standing.
--
-- ---------------------------------------------------------------------------
-- Ranges are PER UNIT, and worked out rather than written down
-- ---------------------------------------------------------------------------
-- There are no bands. Every unit carries its own activation radius, derived
-- from what that unit can actually do:
--
--  * a shooter is MEASURED -- the longest rangeMaxAltMax over the weapons it
--    is actually carrying, read off a live unit of that type and then reused
--    for every unit of the type in the mission
--  * a type nothing has seen standing yet gets an estimate off its DCS
--    attributes (EWR, SAM SR, Long-Range SAM, AAA, ...) until it is measured
--  * a unit that looks but does not shoot -- a search radar, an EWR -- takes
--    the largest reach in its OWN group instead, times Sensor_margin, so it
--    stands well outside the ring of launchers it cues
--  * anything with no reach at all gets Base
--
-- and the answer is `reach * Margin + Base`, because a culled object cannot
-- detect, shoot or be shot: it has to exist BEFORE it would matter.
--
-- Nothing is named anywhere in that, so an SA-2 site and an SA-10 site each
-- get the right answer, and so does a mod nobody has ever heard of. Use
-- `Ranges` to see what a group worked out, and `Set_range` when it is wrong.
--
-- A unit comes back at its radius and does not go down again until the player
-- is `Hysteresis` further out than that. Every change of state rebuilds the
-- whole group, so without that band a player parked on one truck's ring would
-- have the entire site destroyed and respawned every time the distance wobbled.
--
-- Every radius above is measured FLAT and from a PLAYER, and both stop being
-- right the moment he lets something go: `Base` is ~15 NM and a SLAM travels
-- more than twice that, so the weapon would fly out past everything standing
-- and arrive over a target culling had taken out of the world.
--
-- So a weapon a player fired is a second thing distance is measured from, on
-- its own terms: `Weapon_range` around it brings anything back, in 3D -- a
-- missile passing 30,000 ft over a convoy is 9 km from it and leaves it culled,
-- one two km out and descending does not -- and floored by nothing, because the
-- whole point is the weapon that outranges `Base`. A restore a weapon forces
-- does not wait for `Budget`.
--
-- The shots come off the player system's own `Event_Shot` callback, so "fired
-- by a player" means exactly what it means everywhere else in the toolbox,
-- multicrew included. AI shots are not tracked. A mission script can watch the
-- same slot -- culling ADDS a handler to it and never replaces yours.
--
-- ---------------------------------------------------------------------------
-- Moving groups keep moving
-- ---------------------------------------------------------------------------
-- With `Simulate_movement` on (the default), a fully culled group is driven
-- along its own route -- on roads or rails where the waypoint says so, at the
-- speed of the leg it is on -- so it comes back where it would have been and
-- resumes its route from there rather than from the start. A partly standing
-- group's culled units follow the part that is up. `State(...).leg` is the
-- waypoint it is heading for.
--
-- ---------------------------------------------------------------------------
-- Groups that appear after Start
-- ---------------------------------------------------------------------------
-- A ground group, ship or static that shows up after `Start` -- Utils.Spawn, a
-- plain coalition.addGroup, an ME trigger -- is registered off its first birth
-- event and judged in that same moment, not on the next tick: with no player in
-- range it is culled as its births arrive. Aircraft are never picked up this
-- way (see the late activation region).
--
-- Its births reach the mission's handlers as normal; the deaths of that cull
-- do not. A group that is not all there yet when its first birth lands is left
-- to the next tick.
--
-- To keep one you spawned, pin it -- in the same call is fine, the pin
-- registers the group itself rather than waiting for the births:
--
--     local grp = convoy:Spawn()   -- any Utils.Spawn class
--     grp:CULL_never()
--
-- ---------------------------------------------------------------------------
-- What is NOT covered (this is a real limit, not an omission)
-- ---------------------------------------------------------------------------
-- ME triggers, mission goals, scoring and the F10 map are evaluated natively
-- and never touch the Lua class tables. A culled group reads as DEAD to
-- "GROUP ALIVE", to "PART OF COALITION IN ZONE", to scoring, and on the map.
-- Any group your mission logic watches that way must be pinned:
--
--     Utils.Culling.Never("Trigger-Watched-Convoy")
-- ---------------------------------------------------------------------------

--#region shared shapes

---What a record is standing on right now, as `State` reports it. A record is
---one GROUP, or one static.
---@alias TGFB.Culling.State
---| "Culled"  # nothing spawned; every unit is a ghost
---| "Partial" # some units spawned, the rest ghosts
---| "Full"    # the whole group is spawned

---What kind of record it is, as `State` reports it.
---@alias TGFB.Culling.Kind "Ground"|"Ship"|"Static"|"Aircraft"

---Anything that names a record: a live group, unit or static handle, a group
---NAME, a unit NAME, or a raw runtime id. Where a call can act on a single
---unit -- `Set_range`, `Force_cull`, `Force_uncull` -- naming a unit picks
---that unit and naming a group picks all of them.
---@alias TGFB.Culling.Target Group|Unit|StaticObject|string|integer

---Options for `Start`. Every field is optional and keeps its default.
---@class TGFB.Culling.Config
---@field Tick? number               seconds between evaluations (default 2)
---@field Budget? integer            most restores to run in one tick, closest first (default 4)
---@field Partial? boolean           let a group come back one part at a time (default true)
---@field Base? number               added to every radius, so also the smallest one, metres (default 27780 -- 15 NM)
---@field Weapon_range? number       how close a PLAYER's weapon in flight brings something back, metres, 3D and NOT floored by Base (default 9260 -- 5 NM)
---@field Margin? number             multiplier on a measured reach (default 1.35)
---@field Sensor_margin? number      multiplier a sensor applies to its group's reach (default 1.5)
---@field Hysteresis? number         fraction past its radius a player must go before a standing unit is culled again; 0 = no band (default 0.15)
---@field Simulate_movement? boolean drive fully culled groups along their route (default true)

---What `State` reports for one record.
---@class TGFB.Culling.Report
---@field state TGFB.Culling.State
---@field kind TGFB.Culling.Kind
---@field name string             the CANONICAL group name
---@field never boolean           pinned live: registered, never distance-culled
---@field late_hold boolean       a late activation not activated yet, or a group DCS had not put in the world at Start
---@field units integer           every unit the record holds
---@field alive integer           the ones not destroyed
---@field spawned integer         the ones standing in DCS right now
---@field range number            the LARGEST radius in the group, metres
---@field reach number            the LARGEST weapon reach in the group, metres (0 = none)
---@field leg integer             the route waypoint it is heading for, 0-based (0 = its start point)

---One row of `Ranges`.
---@class TGFB.Culling.Range
---@field name string
---@field type string
---@field id integer
---@field range number    this unit's activation radius, metres
---@field sensor boolean  looks but does not shoot
---@field alive boolean
---@field spawned boolean
---@field pinned boolean  `Set_range` was used, so the model leaves it alone

---What `Stats` reports for the whole system. Counted by RECORD.
---@class TGFB.Culling.Stats
---@field records integer
---@field culled integer
---@field partial integer
---@field full integer
---@field pinned integer     records with `never` set
---@field late_hold integer  records with `late_hold` set
---@field running boolean
---@field ticks integer      evaluations since Start

---What `Units` reports. Counted by UNIT, where `Stats` counts records, so a
---PARTIAL group contributes to both `active` and `culled` at once.
---`total` == `active` + `culled` + `dead`.
---@class TGFB.Culling.Census
---@field total integer    every unit the system holds a record for
---@field active integer   standing in DCS right now
---@field culled integer   hidden by the system; still "there" to the mission
---@field dead integer     destroyed units a record still holds -- usually 0: a unit killed in the world leaves its record at once, and `total` shrinks instead
---@field records integer  groups + statics holding the above
---@field mission integer  units the ME placed, EVERY category -- including the ones culling never touches

---What `Probe` reports. Every field answers one assumption the design rests
---on, against the DCS build actually running.
---@class TGFB.Culling.Probe
---@field Object_is_table boolean     the Object class global is a table
---@field Unit_is_table boolean       the Unit class global is a table
---@field Group_is_table boolean      the Group class global is a table
---@field parent_chain boolean        the LuaClass inheritance chain is walkable
---@field shadowed_on_child boolean   EXPECTED FALSE -- getPoint is Object's, and a raw hit on Unit means a second copy was planted where it does not belong
---@field world_onEvent boolean       world.onEvent is present and replaceable
---@field patch_intact boolean        no script has redefined a method out from under us
---@field patched integer             how many methods the install actually took
---@field records integer|nil         nil until Start has run

--#endregion

--#region the module table

---@class TGFB.Utils.Culling
---@field enum TGFB.Utils.Culling.enum
local Culling = {}

---The integer side of the two enums -- what `CULL_state` answers with. `State`
---reports the same values by NAME (`TGFB.Culling.State`).
---@class TGFB.Utils.Culling.enum
local enum = {}

---@enum TGFB.Culling.State_id
enum.State = {
    Culled = 0,
    Partial = 1,
    Full = 2,
}

---@enum TGFB.Culling.Kind_id
enum.Kind = {
    Ground = 0,
    Ship = 1,
    Static = 2,
    Aircraft = 3,
}

---Sweep the mission and start the loop.
---
---Call it ONCE. Loading the toolbox already patched the DCS class tables --
---that has to happen before any script runs -- but nothing is culled and no
---record exists until this call. Until then every patched method forwards
---straight through to DCS.
---
---Two sweeps run here: everything the spawn system already models, and
---everything the parsed mission tree holds (which is the only place a group
---that has never existed can be seen). Every late activation goes dormant from
---this moment -- see the late activation region. Calling it again while it is
---running does nothing and returns true.
---@param options? TGFB.Culling.Config
---@return boolean running
function Culling.Start(options) end

---Stop the loop and PUT THE MISSION BACK: everything still alive is spawned
---again at once, ignoring `Budget`. Late activation holds stay held -- DCS
---never started them. Records are kept, so anything that could not be put back
---goes on answering out of its snapshot, and `Start` picks up from here.
function Culling.Stop() end

---Pin a record live, or release the pin.
---
---Pinning UNCULLS it on the spot -- no waiting for the next tick: "never cull
---this" that left something culled would be the wrong answer. Use it for any
---group ME triggers or the scoring system watch (see the note at the top of
---this file).
---
---A group spawned this frame has no record yet -- its births are still on
---their way -- and pinning it by handle or by name registers it there and
---then, so the pin is not lost. A raw id cannot do that.
---
---A late activation that has not been activated is NOT spawned by a pin: the
---pin is kept, and the group stands the moment it is activated.
---
---`pin = false` releases it; distance decides again from the next tick.
---@param target TGFB.Culling.Target
---@param pin? boolean  default true
---@return boolean found
function Culling.Never(target, pin) end

---Pin every record whose group name starts with `prefix`.
---
---Works before OR after `Start`: the prefix is remembered for everything that
---attaches later -- the sweep at `Start`, and any group spawned after it --
---and anything already registered is pinned, and unculled, on the spot.
---@param prefix string
function Culling.Never_prefix(prefix) end

---Override an activation radius, in metres.
---
---Naming a UNIT sets that unit; naming a GROUP sets every unit in it. A radius
---set this way is pinned -- the reach model leaves it alone from then on, even
---after it measures the type for real.
---
---This is the setting that matters most. A culled object cannot shoot, so a
---site whose radius sits inside its own engagement envelope stops being a
---threat exactly when it should not be:
---
---     Utils.Culling.Set_range("SAM-Site-3", 160000)
---     Utils.Culling.Set_range("SAM-Site-3-Big-Bird", 200000)
---@param target TGFB.Culling.Target
---@param meters number
---@return boolean ok
function Culling.Set_range(target, meters) end

---Every unit of a record with the radius it worked out for itself. This is how
---you check the model rather than guess at it -- a search radar's `range`
---should be well clear of its launchers'. The group's own reach is
---`State(target).reach`.
---@param target TGFB.Culling.Target
---@return TGFB.Culling.Range[]|nil
function Culling.Ranges(target) end

---What one record is doing. `nil` when nothing is registered for `target`.
---@param target TGFB.Culling.Target
---@return TGFB.Culling.Report|nil
function Culling.State(target) end

---Cull now, whatever the distance says. Naming a UNIT takes out that unit
---alone; naming a group takes out the group. The loop puts it back on the next
---tick if a player is close, and a pinned record comes back on the next tick
---regardless.
---
---Handed a POLY it only takes that zone off the uncull list (see
---`Force_uncull`); what the zone kept standing is culled by the next tick if
---nothing else wants it. `false` when the zone was not filed.
---@param target TGFB.Culling.Target
---@return boolean ok
---@overload fun(zone: TGFB.Poly): boolean
function Culling.Force_cull(target) end

---Spawn it back now, whatever the distance says. Naming a UNIT brings back that
---unit; naming a group brings back every living unit of it. On a late
---activation hold this is `Activate`. The loop may cull it again on the next
---tick if nobody is near -- pin it with `Never` to make it stick.
---
---Handed a POLY it files that zone instead: from the next tick on, every living
---unit inside it stands whatever the distance says, until `Force_cull(zone)`
---takes the zone back off. Works before or after `Start`. `false` when the
---zone is already filed.
---@param target TGFB.Culling.Target
---@return boolean ok
---@overload fun(zone: TGFB.Poly): boolean
function Culling.Force_uncull(target) end

---Activate a late activation hold -- the same thing `Group:activate()` does.
---Fails when the record is not held; use `Force_uncull` for anything else.
---@param target TGFB.Culling.Target
---@return boolean ok
function Culling.Activate(target) end

---Counts across the whole system, by record. Empty-ish before `Start`.
---@return TGFB.Culling.Stats
function Culling.Stats() end

---How many units culling is responsible for, and what they are doing right
---now.
---
---Two different totals, and they are not the same number:
---
--- * `mission` is what the ME placed, every category. Read off the parsed
---   mission tree, so it answers before `Start` too, and it never changes.
--- * `total` is what culling holds records for -- `active` + `culled` + `dead`.
---   Zero before `Start`. Smaller than `mission`, because the category gate
---   turns away aircraft that are not late activations, client slots, and
---   anything carrying a carrier or a FARP, and those get no record at all.
---
---A PARTIAL group contributes to both `active` and `culled` at once, which is
---the point of a partial spawn and the one thing `Stats` cannot show.
---
---     local u = Utils.Culling.Units()
---     env.info(u.active .. " standing, " .. u.culled .. " hidden, of "
---              .. u.total .. " managed (" .. u.mission .. " in the mission)")
---@return TGFB.Culling.Census
function Culling.Units() end

---Check the assumptions the patch rests on against this DCS build.
---
---Run it FIRST when culling misbehaves after a DCS patch: it says whether the
---class tables still look the way the system needs them to, and whether
---another script has redefined a method out from under us.
---@return TGFB.Culling.Probe
function Culling.Probe() end

---No-op that logs. The culling system has no OG global to go back to -- there
---was no OG culling system -- so it is reachable only as `Utils.Culling`.
---@return boolean
function Culling.setup() end

--#endregion

--#region injected DCS class methods

-- Loading the toolbox plants these on the DCS class tables, beside the UTILS_*
-- helpers. They are NOT fields of the module table.
--
-- The point of them is that a script holds a UNIT, not a registry:
--
--     if group:CULL_active() then ... end
--     group:CULL_never()
--
-- An object the system has no record for -- a weapon, a scenery object, an
-- airfield -- answers false / 0 / nil rather than erroring, so these are safe
-- to call on anything, and safe to call before Start.
--
-- Two signatures differ from Utils.Culling on purpose: CULL_state answers the
-- INTEGER (compare it against Utils.Culling.enum.State), and CULL_range /
-- CULL_set_range are plain metres.

---@class Object
---@field CULL_able fun(self: Object): boolean            registered and not pinned
---@field CULL_active fun(self: Object): boolean          THIS object is a ghost right now
---@field CULL_state fun(self: Object): TGFB.Culling.State_id|nil  its record's state; nil = no record
---@field CULL_range fun(self: Object): number            this unit's own radius, metres
---@field CULL_set_range fun(self: Object, meters: number): boolean
---@field CULL_now fun(self: Object): boolean             cull the group this belongs to
---@field CULL_restore fun(self: Object): boolean         spawn it back whole
---@field CULL_never fun(self: Object, pin?: boolean): boolean  see `Utils.Culling.Never` -- registers a record that does not exist yet

-- The same eight land on Unit, StaticObject, Weapon, SceneryObject and Airbase.

---Group is not an Object in DCS, so it carries its own set -- and `CULL_active`
---means something slightly different on it: a group is culled when it is not
---standing WHOLE, so a partly restored SAM site reports true while its search
---radar is up. Ask a unit when you want to know about that unit.
---@class Group
---@field CULL_able fun(self: Group): boolean
---@field CULL_active fun(self: Group): boolean           not Full -- Culled OR Partial
---@field CULL_state fun(self: Group): TGFB.Culling.State_id|nil
---@field CULL_range fun(self: Group): number             the LARGEST radius in the group
---@field CULL_set_range fun(self: Group, meters: number): boolean
---@field CULL_now fun(self: Group): boolean
---@field CULL_restore fun(self: Group): boolean
---@field CULL_never fun(self: Group, pin?: boolean): boolean  works on a group spawned this frame
---@field CULL_activate fun(self: Group): boolean         activate a late activation hold

--#endregion

--#region late activation

-- Every group the ME marked lateActivation -- ground, ship, AND aircraft -- is
-- a DORMANT GHOST from `Start`: the inactive copy DCS keeps of it is destroyed,
-- and the record answers for the group instead. Where DCS has not put it in the
-- world yet, that is retried every tick. A dormant group:
--
--   * answers isActive() false, as an inactive group does
--   * is left out of world.searchObjects
--   * is never brought in by distance -- that would bypass the mission's own
--     activation logic
--
-- Activation ends it, by any of the usual routes -- all of them are patched:
--
--     Group.getByName("Reinforcements"):activate()
--     trigger.action.activateGroup(Group.getByName("Reinforcements"))
--     -- or the ME's own "GROUP ACTIVATE" trigger action
--
-- What happens then:
--
--   * a ground group or ship wakes as an ordinary CULLED record, and stands
--     when a player comes in range -- activating something on the far side of
--     the map costs nothing until somebody gets near it
--   * an aircraft is spawned whole at once and then left alone for good: one
--     that vanished mid-flight would come back as a different aircraft
--   * a pinned group (`Never`) is spawned whole at once
--   * with culling stopped, it is spawned whole at once
--
-- It comes back from its own template under its original NAMES, so triggers
-- and scripts keyed on names keep matching. DCS draws its own runtime ids on
-- every spawn -- key on names, not on ids.
--
-- A group activated some way culling never sees is released by its birth
-- event instead, so that works too.
--
-- NOT held, and not by omission:
--   * statics  -- the ME has no lateActivation for them, so there is nothing
--                 to hold
--   * client and player slots -- never registered at all
--   * carriers and FARPs -- excluded whole-group everywhere
--
-- The spawn system is unaffected: Utils.Spawn.Add(...):Copy_from(name) reads
-- env.mission, which culling never touches.

--#endregion

--#region events

-- Anything culling spawns or destroys is SILENT. world.onEvent is replaced
-- with a filter that drops the births of a culling restore and the deaths of a
-- culling cull (and of a late activation being parked), and every handler in
-- the mission sits behind it -- a plain world.addEventHandler, a MOOSE
-- handler, and TGFB's own C++ handlers alike, because all of them are entries
-- in world.eventHandlers.
--
-- Real births and real deaths are untouched -- including the births of a group
-- spawned after Start that culling then culls on arrival. A unit killed while
-- it was culled still reads as dead:
--
--     u:isExist()   -- false
--     u:getLife()   -- 0
--     Unit.getByName(u:getName())   -- nil
--     group:getSize()               -- one fewer
--
-- Culled is not dead. Dead while culled stays dead.

--#endregion
