---@meta tgfb.Utils
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- require("tgfb.Utils")  ->  the Utils toolbox (port of reference/Tools.lua).
--
-- Source of truth: src/Modules/Tools/spawn_tools.cpp (luaopen_tgfb_Utils) and
-- src/Modules/Tools/modules/utils/include/Utils.hpp.
--
--     local Utils = require("tgfb.Utils")
--
-- require("tgfb.utils") works too -- the lower-case name is its own export that
-- forwards to this one (DLL export names are case-sensitive), so both spellings
-- hand back the SAME table. See API/utils_lowercase.lua.
--
-- The module creates NO globals. The OG global `Color` table is Utils.Color,
-- and Utils.Math.Vector / Utils.Math.Spline are the very tables
-- require("tgfb.vector") / require("tgfb.spline") hand back (loading Utils
-- opens both).
--
-- Loading it DOES inject the UTILS_* methods onto the DCS class tables (Unit,
-- Group, Airbase, Warehouse, Object, Weapon, SceneryObject, StaticObject) --
-- see the bottom of this file.
--
-- Loading it ALSO patches the DCS class tables for the culling system, and
-- plants the CULL_* methods beside the UTILS_* ones. Nothing is culled until
-- Utils.Culling.Start() is called -- see API/culling.lua.
--
-- Utils.Spawn is the whole spawn system: DCS_DB's Unit_DB / Payload_DB,
-- Utils.Spawn.Task (the tasking system -- one factory per DCS action plus the
-- ME's availability rule), and Utils.Spawn.Add with the four spawn classes,
-- which are native C++ (src/Modules/Tools/modules/Spawning/). The classes have
-- their own annotation file: API/spawn.lua.
--
-- THE SPAWN SIDE IS GENERATED. `TGFB.Dump_DB(dir)` writes three files, and
-- every type this one hangs off Utils.Spawn is declared in them:
--
--   1) Unit_DB.lua     TGFB.Unit_DB -- declared over the dumped table itself,
--   2) Payload_DB.lua  TGFB.Payload_DB and the shapes inside an entry. The
--                      class sits on the real data, so what completes is the
--                      airframes and stores DCS published, not a
--                      table<string, string>. They move every patch; that is
--                      exactly why the dump and not this file resolves them.
--   3) Tasking_DB.lua  every tasking type there is -- the action classes
--                      (Task_attackGroup and friends), the call signature of
--                      every factory, a class per table the tasking system
--                      builds (down to [group type][task][action kind]), the
--                      wrappers, the enum, the availability aliases, and the
--                      OG surface: TGFB.Task.OG.* , its tables and its
--                      positional calls.
--
-- Point Dump_DB at a folder on the workspace library path and the fields below
-- complete, arguments included.
--
-- This file only NAMES those types on the toolbox. Nothing in the generated
-- files mentions `Utils` -- none of them declares a global at all -- so
-- mounting the toolbox somewhere else costs nothing.
-- ---------------------------------------------------------------------------

--#region shared shapes

---A DCS colour as the engine wants it: {r, g, b, a}, each component 0..1.
---@alias TGFB.Color number[]

---trigger.action line style.
---@alias TGFB.LineType
---| 0 # NO_LINE
---| 1 # SOLID
---| 2 # DASHED
---| 3 # DOTTED
---| 4 # DOT_DASH
---| 5 # LONG_DASH
---| 6 # TWO_DASH

---A raw search volume, accepted anywhere a trigger-zone NAME is.
---@class TGFB.TriggerZone
---@field point vec3
---@field radius number

---Four corners of a quad, in TL, TR, BL, BR order.
---@alias TGFB.Quad vec3[]

---A route: a group NAME, a live DCS group handle, an array of points, or a
---Spline.
---@alias TGFB.Route string|Group|TGFB.VecLike[]|TGFB.Spline

--#endregion

--#region Utils.enum

---`Utils.enum` -- every constant the calls in this file take, by name.
---
---The enums below are ASSIGNMENTS onto this table, not `@field` lines over a
---bare local. LuaLS reads an `@enum` NAME as the enum's VALUE type, so a field
---typed with one is just a number and `Utils.enum.Safe_Type.Full` completes
---nothing. Assigning the table is what puts the keys somewhere an editor can
---see them -- the same shape the DCS Scripting Library uses for
---`land.SurfaceType`, and nothing goes global for it.
---@class TGFB.Utils.enum
---@field Typenames table<integer, table<string, string>>  keyed by Unit.Category -> { display name = typename }. Resolved LAZILY out of Utils.Spawn.Unit_DB.ALL, so it reads nil until DCS_DB has published (the OG hard-errored there).
local enum = {}

---How hard a unit lookup checks before it answers.
---@enum TGFB.Safe_Type
enum.Safe_Type = {
    Full    = 0, --- all protections
    Limited = 1, --- skips the exist-check (late activation)
}

---F10 map icon templates. OG key spellings kept verbatim, typos included.
---@enum TGFB.Draw_types
enum.Draw_types = {
    Arrow        = 0,
    Smoke        = 1,
    laser        = 2,
    House        = 3,
    HQ           = 4,
    Factory      = 5,
    target       = 6,
    flag         = 7,
    LZ_heli      = 8,
    IFF_Friently = 9,
    IFF_Neutral  = 10,
    IFF_Enemy    = 11,
    Fill_Stripe  = 12,
    Binoculairs  = 13,
    Parachute    = 14,
    Plane        = 15,
    Heli         = 16,
    Ship         = 17,
    Car          = 18,
    Tank         = 19,
    tower        = 20,
    SAM          = 21,
    clock        = 22,
    EWR          = 23,
    Shorad       = 24,
    Box          = 25,
}

---Unit selector for Utils.Math.Distance_Conversions. Also on the class itself,
---as `Utils.Math.Distance_Conversions.Converted`, the way the C++ nests it.
---@enum TGFB.Converted
enum.Converted = {
    Feet       = 0,
    Nautical   = 1,
    Meter      = 2,
    Kilometers = 3,
}

---Unit selector for Utils.Math.Speed_Conversions. The OG name `Converted`
---belongs to the DISTANCE one, so the other three carry their class in the key
----- and each is on its own class table as `.Converted` as well.
---@enum TGFB.Speed_Converted
enum.Speed_Converted = {
    Meters_sec = 0,
    Kph        = 1,
    Mph        = 2,
    Knots      = 3,
    Fpm        = 4, -- feet per minute
    Fps        = 5, -- feet per second
}

---Unit selector for Utils.Math.Time_Conversions.
---@enum TGFB.Time_Converted
enum.Time_Converted = {
    Seconds      = 0,
    Milliseconds = 1,
    Minutes      = 2,
    Hours        = 3,
    Days         = 4,
}

---Unit selector for Utils.Math.Mass_Conversions.
---@enum TGFB.Mass_Converted
enum.Mass_Converted = {
    Kilograms = 0,
    Grams     = 1,
    Pounds    = 2,
    Tonnes    = 3,
}

--#endregion

--#region Utils.Color

---@class TGFB.Utils.Color
local Color = {}

---"AARRGGBB" or "RRGGBB" -> {r, g, b, a}, each 0..1.
---@param hex string
---@return TGFB.Color
function Color.Hex(hex) end

---{r, g, b, a} -> "#RRGGBBAA".
---@param color TGFB.Color
---@return string
function Color.To_Hex(color) end

--#endregion

--#region Utils.Zone

---@class TGFB.Utils.Zone
local Zone = {}

---Closest object inside a trigger zone (by name) or inside a raw search
---volume. nil when the zone holds nothing.
---@param Zonename string|TGFB.TriggerZone
---@return Object|nil
function Zone.Get_obj_zone(Zonename) end

---The MGRS cell containing `pos`, as its four corners.
---@param pos TGFB.VecLike
---@param precision number   MGRS digits
---@param overlap_corr? boolean  default TRUE; only an explicit false turns it off
---@return TGFB.Quad
function Zone.Quad_From_MGRS(pos, precision, overlap_corr) end

---Split a quad into a grid of smaller quads. Runs inline (the OG spread it
---over timer ticks).
---@param corners TGFB.Quad
---@param resolution number
---@return TGFB.Quad[]
function Zone.Subdivide_Quad(corners, resolution) end

--#endregion

--#region Utils.Markers

---@class TGFB.Utils.Markers
---@field list table<integer, boolean>  proxy over the C++ marker register -- keyed reads and writes work, but pairs() cannot walk it; use All()
local Markers = {}

---Snapshot of the marker register as a REAL table -- what pairs() needs.
---@return table<integer, boolean>
function Markers.All() end

---A marker id nothing else in this mission has used. Registers it in .list.
---@return integer
function Markers.Get_new() end

---Draw a route as a filled shape on the F10 map.
---@param Gp TGFB.Route
---@param Mk_id integer
---@param coal coalition.side
---@param color TGFB.Color
---@param colorfill TGFB.Color
---@param linenbr TGFB.LineType
function Markers.Draw_route(Gp, Mk_id, coal, color, colorfill, linenbr) end

---Draw a route as connected line segments.
---@param Gp TGFB.Route
---@param coal coalition.side
---@param color TGFB.Color
---@param linenbr TGFB.LineType
---@return integer[] mk_ids  the ids it used
function Markers.Draw_route_line(Gp, coal, color, linenbr) end

---Draw one of the Utils.enum.Draw_types icon templates.
---@param Type TGFB.Draw_types
---@param Point TGFB.VecLike
---@param coal coalition.side
---@param size number
---@param color TGFB.Color
---@param rotation? number  degrees, default 0
---@param fill? TGFB.Color
---@param txt? string
---@return integer[] mk_ids
function Markers.Draw_Icon(Type, Point, coal, size, color, rotation, fill, txt) end

--#endregion

--#region Utils.Table

---@class TGFB.Utils.Table
---@field Table_to_string_lookup table  OG recursion register; the real one is C++-side now and nothing reads this
local Table = {}

---Serialise a table.
---@param tbl table
---@param indent? integer
---@param line? integer
---@return string text
---@return integer|nil line  running line count (nil at the top level)
function Table.Table_to_string(tbl, indent, line) end

---A random entry (mist.random folded in). Walks the table, so it draws over
---ALL keys, array part included.
---
---Always rolls on the shared stream. `require("tgfb.rng").Pick(tbl)` is the
---same two returns off a stream you can seed -- and it draws a list by index
---instead of walking it.
---@generic K, V
---@param tbl table<K, V>
---@return V|nil value  nil when tbl is not a table, or is empty
---@return K|nil key
function Table.Get_rand_key(tbl) end

---Deep copy. Handles recursion and shares (does not clone) metatables. Takes
---anything -- a non-table value comes straight back, which is why the type is
---unconstrained.
---@generic T
---@param object T
---@return T
function Table.copy(object) end

---Entry count, including non-array keys.
---@param tbl table
---@return integer
function Table.get_table_size(tbl) end

---Group name -> a Spline of its Mission Editor route.
---@param Gp string
---@return TGFB.Spline
function Table.Make_WP_Table(Gp) end

---Insert `value` at `pos`, shifting the rest up. Works on a deep COPY -- the
---table you pass is untouched and the new array is what comes back.
---@generic V
---@param tbl table<any, V>
---@param value V
---@param pos number
---@return V[]
function Table.Insert_pos(tbl, value, pos) end

---Join the VALUES of both tables into one fresh array (keys discarded).
---@generic V
---@param T1 table<any, V>
---@param T2 table<any, V>
---@param copy_? boolean  deep-copy the entries
---@return V[]
function Table.Join(T1, T2, copy_) end

---Search for a value.
---@generic K, V
---@param T1 table<K, V>
---@param Entry V
---@return boolean found
---@return K|nil key  nil when not found
function Table.Find(T1, Entry) end

---Entries of T1 that are not in T2. Keys are kept, so what comes back is the
---same shape as what went in.
---@generic K, V
---@param T1 table<K, V>
---@param T2 table<K, V>
---@param Filter? boolean
---@return table<K, V>
function Table.Get_diff(T1, T2, Filter) end

--#endregion

--#region Utils.Unit

---One runway strip of an airbase.
---@class TGFB.Runway
---@field name string          the runway designator
---@field quad TGFB.Quad       {1..4 = vec3}, the OG shape
---@field spline TGFB.Spline   the same rectangle as a Spline (In_Spline / area / drawing)
local Runway = {}

---Grow (>1) or shrink (<1) the strip PER AXIS, about its own centre and along
---the STRIP's own axes -- so `width` fattens it sideways and `length` stretches
---it out past the thresholds, whatever compass heading the runway lies on.
---This is the OG's hardcoded margin fudge made explicit; Get_AB_Runways_poly
---has already applied one pass of it before you get the strip.
---MUTATES and returns self, so it chains.
---@param width number
---@param length number
---@return TGFB.Runway self
function Runway:scale(width, length) end

---@class TGFB.Utils.Unit
---@field store table  OG route cache; cached C++-side now and nothing reads this
local Unit_t = {}

---Is this handle a live object? Probes the RAW handle, so it serves Object /
---Unit / StaticObject / Group alike.
---@param Object any
---@param Level? TGFB.Safe_Type  default Full
---@return boolean
function Unit_t.Safe_check(Object, Level) end

---How much of the unit is left, as a FRACTION: life / life0, so 1 is pristine
---and 0.5 is half dead. A dead or invalid handle reads 0.
---@param Un Unit
---@return number  0..1
function Unit_t.getUnitHealth(Un) end

---The group's health as the mean over its units -- but in PERCENT, 0..100, not
---the 0..1 the per-unit call hands back. That mismatch is the OG's; it is kept.
---An empty or dead group reads 0.
---@param group Group
---@return number  0..100
function Unit_t.getGroupHealth(group) end

---True while AT LEAST ONE unit of the group is still alive. Cheaper and more
---honest than testing getGroupHealth() > 0 when all you want is "is this group
---still a thing".
---@param group Group
---@return boolean
function Unit_t.Is_Group_alive(group) end

---Average position of every unit in the group.
---@param gp Group|string  a live handle or a group name
---@return vec3
function Unit_t.getAvrPoint(gp) end

---The group's ME route table -- the `route` the Mission Editor wrote for it,
---not what its controller is running right now.
---
---Recovered from the spawn class the group was built with when this DLL spawned
---it, otherwise from env.mission. Empty table when neither has it.
---@param gp Group
---@return Task_Mission  the route as the Mission task that flies it
function Unit_t.Get_Task_gp(gp) end

---Ground speed: the magnitude of the unit's velocity vector.
---@param un Unit
---@return number  m/s
function Unit_t.get_speed(un) end

---Altitude above SEA level -- the barometric/MSL number.
---@param un Unit
---@return number  MSL altitude, metres
function Unit_t.get_alt(un) end

---Altitude above the GROUND under the unit (MSL minus terrain height) -- what
---the radar altimeter reads, and the right test for "has it landed yet".
---@param un Unit
---@return number  AGL altitude, metres
function Unit_t.get_radar_alt(un) end

---Heading in DEGREES.
---@param un Unit
---@param rawHeading? boolean  default TRUE -- false adds the true-north correction
---@return number
function Unit_t.Get_Heading(un, rawHeading) end

---Every runway of the airbase as a strip rectangle -- name, quad and Spline
---per strip, so you can draw it, test points against it, or measure it.
---
---The strips come back ALREADY padded by the house margin (1.25 wide, 1.4
---long, applied for you), which is what makes overruns and the first few
---metres of taxiway still count as "on the runway". Call :scale() on top for
---anything tighter or looser.
---@param AB Airbase
---@return TGFB.Runway[]
function Unit_t.Get_AB_Runways_poly(AB) end

---The airbase as one crude circle: the field centre (its own point averaged in
---with every runway centre) and a radius that reaches the furthest parking
---spot, padded by an eighth of the longest strip. The cheap "am I at this
---airfield" test, and the fallback for anything with no runways.
---@param AB Airbase
---@return vec3 center
---@return number radius
function Unit_t.Get_AB_Circle(AB) end

---The airbase as an actual FOOTPRINT: the convex hull around its runways and
---parking, plus that shape's centroid. Tighter than the circle, and what you
---want for drawing the field on the F10 map.
---@param AB Airbase
---@return vec3 centroid
---@return vec3[] hull  falls back to the circle when no hull can be built
function Unit_t.Get_AB_Poly(AB) end

---Nearest airbase to the unit -- airfields, FARPs and carriers alike.
---@param Un Unit
---@return Airbase
function Unit_t.get_AB(Un) end

---[Warning] this DESTROYS the unit and puts a static in its place.
---@param Un Unit
---@return StaticObject|nil
function Unit_t.Spawn_as_static(Un) end

---What the unit is carrying right now, named in payload-DB terms: one mount
---per pylon, so a result goes straight back into Aircraft.Payload:Add_weapon.
---
---A RECONSTRUCTION, not a readout -- DCS never says which store sits on which
---station. getAmmo counts rounds by weapon type with no pylon attached, the DB
---says what each pylon COULD take, and the rounds on board are spent across
---the pylons that could hold them. Exact where one store on one pylon carries
---the round; a plausible loadout where the airframe can hang the same round
---off several stations, or off a rack. The ME template (Utils.Spawn) is the
---only place a unit's REAL CLSIDs are written down.
---@param Un Unit
---@return table<string, TGFB.Spawn.Mount> stores  keyed by pylon display name
function Unit_t.Get_payload_DB(Un) end

---Units inside a Poly_manager zone.
---@param Zone_ TGFB.Poly
---@return Unit[]
function Unit_t.Get_Units(Zone_) end

-- Utils.Unit.Destroy_all_units is deliberately NOT ported.

--#endregion

--#region Utils.Math

-- ---------------------------------------------------------------------------
-- The unit conversions -- Distance / Speed / Time / Mass.
--
-- All four are the SAME object with a different unit table: a number plus the
-- unit it is currently in, normalised to a base unit (metres / m/s / seconds /
-- kilograms) on construction. `:to(unit)` converts and MUTATES, `:get(unit)`
-- converts without touching it, `:from(n)` reads a number in the current unit
-- back into the base one, and `:base()` is the base-unit value.
--
--     local D = Utils.Math.Distance_Conversions(Utils.enum.Converted.Nautical, 12)
--     D:to(Utils.enum.Converted.Meter)   -- 22224
--
-- Every unit size is derived from Utils.Math.NM / FOOT / MILE / POUND, so a
-- unit that appears in two classes cannot disagree with itself -- which is what
-- makes the cross-type conversions (Distance <-> Speed <-> Time) exact rather
-- than approximately right.
--
--     local D = Utils.Math.Distance_Conversions(Utils.enum.Converted.Nautical, 120)
--     local S = Utils.Math.Speed_Conversions(Utils.enum.Speed_Converted.Knots, 450)
--     D:Time_at(S):Clock()              -- "00:16:00"
--
-- `+ - * /` and `< <= ==` are all bound, so two of the same class add and
-- compare directly; `:Equals(n)` is the comparison against a bare NUMBER, which
-- Lua's __eq cannot carry (it only fires between two userdata of one type).
-- ---------------------------------------------------------------------------

---A distance, held in METRES.
---@class TGFB.Distance_Conversions
---@field To_Convert number                 the working value
---@field Current_converted TGFB.Converted  the unit To_Convert is currently in
---@operator add(TGFB.Distance_Conversions): TGFB.Distance_Conversions
---@operator sub(TGFB.Distance_Conversions): TGFB.Distance_Conversions
---@operator mul(number): TGFB.Distance_Conversions
---@operator div(number): TGFB.Distance_Conversions
local Distance_Conversions = {}

---OG Percition_float -- printf round-trip.
---@param precision? integer  decimals, default 2
---@return number
function Distance_Conversions:decimalpoint(precision) end

---OG Round -- floor/ceil split at `precision`.
---@param precision? number  default 0.5
---@return number
function Distance_Conversions:Rounding(precision) end

---Convert to `Unit_`, MUTATE, and return the converted value.
---@param Unit_ TGFB.Converted
---@return number
function Distance_Conversions:to(Unit_) end

---Read `Number` as a value in the CURRENT unit and normalise it to metres.
---@param Number number
---@return number
function Distance_Conversions:from(Number) end

---`to()` without the mutation.
---@param Unit_ TGFB.Converted
---@return number
function Distance_Conversions:get(Unit_) end

---The value in METRES, whatever unit it currently reads in.
---@return number
function Distance_Conversions:base() end

---Clamp, in the CURRENT unit. Returns self, so it chains.
---@param min number
---@param max number
---@return TGFB.Distance_Conversions self
function Distance_Conversions:Clamp(min, max) end

---How long this distance takes at that speed.
---@param speed TGFB.Speed_Conversions
---@return TGFB.Time_Conversions
function Distance_Conversions:Time_at(speed) end

---The speed that covers this distance in that time.
---@param time TGFB.Time_Conversions
---@return TGFB.Speed_Conversions
function Distance_Conversions:Speed_over(time) end

---Assign a raw number (Lua has no assignment metamethod). Returns self.
---@param Number number
---@return TGFB.Distance_Conversions self
function Distance_Conversions:Set(Number) end

---Compare against a bare number.
---@param Compare number
---@return boolean
function Distance_Conversions:Equals(Compare) end

---A speed, held in METRES PER SECOND.
---@class TGFB.Speed_Conversions
---@field To_Convert number
---@field Current_converted TGFB.Speed_Converted
---@operator add(TGFB.Speed_Conversions): TGFB.Speed_Conversions
---@operator sub(TGFB.Speed_Conversions): TGFB.Speed_Conversions
---@operator mul(number): TGFB.Speed_Conversions
---@operator div(number): TGFB.Speed_Conversions
local Speed_Conversions = {}

---@param precision? integer  decimals, default 2
---@return number
function Speed_Conversions:decimalpoint(precision) end

---@param precision? number  default 0.5
---@return number
function Speed_Conversions:Rounding(precision) end

---@param Unit_ TGFB.Speed_Converted
---@return number
function Speed_Conversions:to(Unit_) end

---@param Number number
---@return number
function Speed_Conversions:from(Number) end

---@param Unit_ TGFB.Speed_Converted
---@return number
function Speed_Conversions:get(Unit_) end

---The value in m/s.
---@return number
function Speed_Conversions:base() end

---@param min number
---@param max number
---@return TGFB.Speed_Conversions self
function Speed_Conversions:Clamp(min, max) end

---How long that distance takes at this speed.
---@param distance TGFB.Distance_Conversions
---@return TGFB.Time_Conversions
function Speed_Conversions:Time_for(distance) end

---How far this speed carries you in that time.
---@param time TGFB.Time_Conversions
---@return TGFB.Distance_Conversions
function Speed_Conversions:Distance_over(time) end

---This speed as a Mach number. ISA, so the altitude is what makes it honest
---above the deck.
---@param altitude? number  metres, default 0
---@return number
function Speed_Conversions:Mach(altitude) end

---@param Number number
---@return TGFB.Speed_Conversions self
function Speed_Conversions:Set(Number) end

---@param Compare number
---@return boolean
function Speed_Conversions:Equals(Compare) end

---A time, held in SECONDS.
---@class TGFB.Time_Conversions
---@field To_Convert number
---@field Current_converted TGFB.Time_Converted
---@operator add(TGFB.Time_Conversions): TGFB.Time_Conversions
---@operator sub(TGFB.Time_Conversions): TGFB.Time_Conversions
---@operator mul(number): TGFB.Time_Conversions
---@operator div(number): TGFB.Time_Conversions
local Time_Conversions = {}

---@param precision? integer  decimals, default 2
---@return number
function Time_Conversions:decimalpoint(precision) end

---@param precision? number  default 0.5
---@return number
function Time_Conversions:Rounding(precision) end

---@param Unit_ TGFB.Time_Converted
---@return number
function Time_Conversions:to(Unit_) end

---@param Number number
---@return number
function Time_Conversions:from(Number) end

---@param Unit_ TGFB.Time_Converted
---@return number
function Time_Conversions:get(Unit_) end

---The value in seconds.
---@return number
function Time_Conversions:base() end

---@param min number
---@param max number
---@return TGFB.Time_Conversions self
function Time_Conversions:Clamp(min, max) end

---How far that speed carries you in this time.
---@param speed TGFB.Speed_Conversions
---@return TGFB.Distance_Conversions
function Time_Conversions:Distance_at(speed) end

---The speed that covers that distance in this time.
---@param distance TGFB.Distance_Conversions
---@return TGFB.Speed_Conversions
function Time_Conversions:Speed_for(distance) end

---"HH:MM:SS".
---@return string
function Time_Conversions:Clock() end

---@param Number number
---@return TGFB.Time_Conversions self
function Time_Conversions:Set(Number) end

---@param Compare number
---@return boolean
function Time_Conversions:Equals(Compare) end

---A mass, held in KILOGRAMS.
---@class TGFB.Mass_Conversions
---@field To_Convert number
---@field Current_converted TGFB.Mass_Converted
---@operator add(TGFB.Mass_Conversions): TGFB.Mass_Conversions
---@operator sub(TGFB.Mass_Conversions): TGFB.Mass_Conversions
---@operator mul(number): TGFB.Mass_Conversions
---@operator div(number): TGFB.Mass_Conversions
local Mass_Conversions = {}

---@param precision? integer  decimals, default 2
---@return number
function Mass_Conversions:decimalpoint(precision) end

---@param precision? number  default 0.5
---@return number
function Mass_Conversions:Rounding(precision) end

---@param Unit_ TGFB.Mass_Converted
---@return number
function Mass_Conversions:to(Unit_) end

---@param Number number
---@return number
function Mass_Conversions:from(Number) end

---@param Unit_ TGFB.Mass_Converted
---@return number
function Mass_Conversions:get(Unit_) end

---The value in kilograms.
---@return number
function Mass_Conversions:base() end

---@param min number
---@param max number
---@return TGFB.Mass_Conversions self
function Mass_Conversions:Clamp(min, max) end

---This mass as a fraction of that one, 0..1 -- a fuel load against the
---airframe's maximum.
---@param total TGFB.Mass_Conversions
---@return number
function Mass_Conversions:Ratio(total) end

---@param density? number  kg per litre, default 0.8 (Jet-A / JP-8 at 15 C)
---@return number  litres
function Mass_Conversions:Fuel_liters(density) end

---@param Number number
---@return TGFB.Mass_Conversions self
function Mass_Conversions:Set(Number) end

---@param Compare number
---@return boolean
function Mass_Conversions:Equals(Compare) end

---@class TGFB.Utils.Math
---@field NM number     metres in one nautical mile, 1852
---@field FOOT number   metres in a foot, 0.3048
---@field MILE number   metres in a statute mile, 1609.344
---@field POUND number  kilograms in a pound, 0.45359237
---@field Vector TGFB.VecLib      == require("tgfb.vector")
---@field Spline TGFB.SplineLib   == require("tgfb.spline")
---@field Distance_Conversions TGFB.Distance_ConversionsLib
---@field Speed_Conversions TGFB.Speed_ConversionsLib
---@field Time_Conversions TGFB.Time_ConversionsLib
---@field Mass_Conversions TGFB.Mass_ConversionsLib
local Math_t = {}

---The class table. Callable to build one, and it carries the unit selector and
---the static conversion beside it.
---@class TGFB.Distance_ConversionsLib : TGFB.Distance_Conversions
---@field Converted TGFB.Converted
---@overload fun(unit: TGFB.Converted, number?: number): TGFB.Distance_Conversions
local Distance_ConversionsLib = {}

---The conversion without an object.
---@param number number
---@param from TGFB.Converted
---@param to TGFB.Converted
---@return number
function Distance_ConversionsLib.Convert(number, from, to) end

---@class TGFB.Speed_ConversionsLib : TGFB.Speed_Conversions
---@field Converted TGFB.Speed_Converted
---@overload fun(unit: TGFB.Speed_Converted, number?: number): TGFB.Speed_Conversions
local Speed_ConversionsLib = {}

---@param number number
---@param from TGFB.Speed_Converted
---@param to TGFB.Speed_Converted
---@return number
function Speed_ConversionsLib.Convert(number, from, to) end

---@param mach number
---@param altitude? number  metres, default 0
---@return TGFB.Speed_Conversions
function Speed_ConversionsLib.From_Mach(mach, altitude) end

---ISA speed of sound, m/s.
---@param altitude? number  metres, default 0
---@return number
function Speed_ConversionsLib.Speed_of_sound(altitude) end

---@class TGFB.Time_ConversionsLib : TGFB.Time_Conversions
---@field Converted TGFB.Time_Converted
---@overload fun(unit: TGFB.Time_Converted, number?: number): TGFB.Time_Conversions
local Time_ConversionsLib = {}

---@param number number
---@param from TGFB.Time_Converted
---@param to TGFB.Time_Converted
---@return number
function Time_ConversionsLib.Convert(number, from, to) end

---@class TGFB.Mass_ConversionsLib : TGFB.Mass_Conversions
---@field Converted TGFB.Mass_Converted
---@overload fun(unit: TGFB.Mass_Converted, number?: number): TGFB.Mass_Conversions
local Mass_ConversionsLib = {}

---@param number number
---@param from TGFB.Mass_Converted
---@param to TGFB.Mass_Converted
---@return number
function Mass_ConversionsLib.Convert(number, from, to) end

---@param liters number
---@param density? number  kg per litre, default 0.8
---@return TGFB.Mass_Conversions
function Mass_ConversionsLib.From_Fuel_liters(liters, density) end

---Nautical miles -> metres, rounded UP.
---@param NM number
---@return number
function Math_t.Nau_M(NM) end

---Metres -> nautical miles, rounded DOWN.
---@param M number
---@return number
function Math_t.M_Nau(M) end

---Floor when the fractional part is within `percition` of the floor, ceil
---otherwise.
---
---OG QUIRK, kept: this is NOT round-half. The default 0.5 rounds half DOWN
---(1.5 -> 1), and any other tolerance shifts the split point rather than
---changing the precision.
---@param num number
---@param percition? number  tolerance, default 0.5
---@return number
function Math_t.Round(num, percition) end

---Round a float to `percition` digits after the point: 1.1759 -> 1.18.
---
---A genuine printf round-trip, like the OG's string.format -- not the
---floor(x * 10^p) / 10^p trick, which disagrees on values the scaling cannot
---represent.
---@param number number
---@param percition? integer  decimals, default 2
---@return number
function Math_t.Percition_float(number, percition) end

---True when a roll passes: `per <= random(0, range or 100)`.
---
---`require("tgfb.rng").Chance(per)` is the same question asked the plain way.
---@param per number
---@param range? number  default 100
---@return boolean
function Math_t.random_per(per, range) end

---Float in [a, b]. No arguments -> [0, 1], like math.random.
---
---The three RNG entry points are separate on purpose: every Lua number is a
---double, so "was that meant to be integral?" is unanswerable at the boundary.
---
---These four (RNG / RNG_int / RNG_raw / random_per) are the OG surface and draw
---from the SAME engine as `require("tgfb.rng")` -- they are kept at their OG
---names and OG behaviour, nothing more. The rng module is the full API (Normal,
---Chance, Coin, Sign, Pick, Shuffle, seeding, reproducible generators); reach
---for it in new code.
---
---OG QUIRK, kept: with only `Start` given, `End` becomes `Start` -- so
---`Utils.Math.RNG(5)` is a draw in [5, 5], i.e. 5. `rng.Get(5)` is [0, 5].
---@param Start? number
---@param End? number
---@return number
function Math_t.RNG(Start, End) end

---Integer in [a, b]. Same one-argument quirk as `Math_t.RNG` above;
---`rng.Int(a)` is the [1, a] one.
---@param Start? number
---@param End? number
---@return integer
function Math_t.RNG_int(Start, End) end

---Full-range integer draw.
---
---A full 64-bit word, which ROUNDS on the way into a Lua number (doubles are
---exact only to 2^53-1). `require("tgfb.rng").Int()` is the honest version:
---uniform over [0, 2^53-1], every value exactly representable.
---@return integer
function Math_t.RNG_raw() end

---Piecewise-linear response curve: map `var` from the input band
---(lower..peek) onto the output band (retmin..retmax). At or below `lower` you
---get retmin, at or above `peek` you get retmax.
---
---OG QUIRK, kept: the sloped middle is offset by `retmax` instead of `retmin`,
---so the ramp does NOT run cleanly from retmin to retmax -- only the two flat
---ends are what you would expect. Reach for ExpRange when you need the honest
---in-between.
---@param var number    the input to map
---@param lower number  input at which the output bottoms out
---@param peek number   input at which the output tops out (OG spelling of "peak")
---@param retmin number output floor
---@param retmax number output ceiling
---@return number
function Math_t.Range(var, lower, peek, retmin, retmax) end

---Exponential response curve -- the same band-to-band mapping as Range, but
---eased, and properly clamped to [retmin, retmax] at both ends.
---
---`k` bends the curve: near 0 it is almost the straight line, large positive
---values stay low and then shoot up near the peak, negative values rise fast
---and then flatten off.
---@param var number
---@param lower number  input at which the output bottoms out
---@param peak number   input at which the output tops out
---@param retmin number output floor
---@param retmax number output ceiling
---@param k number  steepness of the bend
---@return number
function Math_t.ExpRange(var, lower, peak, retmin, retmax, k) end

---Points on the line P2 -> P1 every `dist` metres.
---@param P1 TGFB.VecLike
---@param P2 TGFB.VecLike
---@param dist? number  default 80
---@return TGFB.Spline
function Math_t.interpolate(P1, P2, dist) end

---Terrain line-of-sight between two points (10 m clearance margin).
---@param P1 TGFB.VecLike
---@param P2 TGFB.VecLike
---@return boolean
function Math_t.LOS_check(P1, P2) end

--#endregion

--#region the module table

---@class TGFB.Utils
---@field Color TGFB.Utils.Color
---@field Zone TGFB.Utils.Zone
---@field Markers TGFB.Utils.Markers
---@field Table TGFB.Utils.Table
---@field Unit TGFB.Utils.Unit
---@field Math TGFB.Utils.Math
---@field enum TGFB.Utils.enum
---@field Spawn TGFB.Utils.Spawn  the spawn system: the DBs, the tasking system and the spawn classes
---@field Culling TGFB.Utils.Culling  the AI culling system -- see API/culling.lua
---@field Log TGFB.Log  the DLL's log verbosity -- see API/log.lua
local Utils = {}

---OG Utils.Color_Hex, kept at the root as well as on Utils.Color.Hex.
---@param hex string
---@return TGFB.Color
function Utils.Color_Hex(hex) end

---Puts the toolbox back at its OG places -- the globals `Utils` and `Color`
---(and, riding along under Utils.Math, `Vector` / `Spline`).
---
---     Utils = require("tgfb.Utils").setup()
---
---A global that is already a table is MERGED into, never dropped: the OG file
---scope opened with `Utils = Utils or {}`, so whatever a script put there
---survives. The module owns every key it built.
---
---`Utils.Spawn` is merged one level deeper, because DCS_DB writes its Unit_DB /
---Payload_DB onto whatever global `Utils.Spawn` it finds -- which can be a table
---of its own when the DB came up first.
---@return TGFB.Utils self
function Utils.setup() end

--#endregion

--#region Utils.Spawn

---The DB tables are the OG's, raw: DCS_DB reads them out of the GUI state and
---writes them here under the OG names, with the OG keys and the OG spellings
---(`Info.Propeties`, `_id`, `_default`). Nothing wraps them -- a mission script
---indexes them exactly as it always did.
---
---What is in them is not written down here, because it changes every patch:
---`TGFB.Dump_DB(dir)` writes the live tables out as "1) Unit_DB.lua" and
---"2) Payload_DB.lua", and each declares its class over the data itself. Those
---files are what `TGFB.Unit_DB` / `TGFB.Payload_DB` resolve to.
---@class TGFB.Utils.Spawn
---@field Unit_DB TGFB.Unit_DB  filled by DCS_DB once the GUI-state hook has published
---@field Payload_DB TGFB.Payload_DB  as above; the per-type tables are built on first index
---@field Task TGFB.Utils.Spawn.Task
---@field GET TGFB.Spawn.GET        from a thing in the mission to the class behind it
---@field Lookups TGFB.Spawn.Lookups  the type-name tests, without a class
---@field enum TGFB.Spawn.enum      every enum the spawn classes take
---@field class TGFB.Spawn.classes  the spawn classes' metatables (identity checks only)
local Spawn = {}

-- TGFB.Unit_DB and TGFB.Payload_DB are NOT declared here. Each is declared in
-- its own dump -- "1) Unit_DB.lua", "2) Payload_DB.lua" -- over the table the
-- DLL actually published, so `Unit_DB.ALL.plane` completes the airframes DCS
-- shipped rather than a table<string, string> that completes nothing. The
-- payload shapes (TGFB.Payload_DB.Entry / .Counter / .Charge / .Info / .Prop)
-- are written out in the second of those, beside the data they describe.

---Start a spawn: pick the action, the place and the side, then pick a class.
---
---     local S  = Utils.Spawn
---     local ac = S.Add(S.enum.action.add, "LZ Alpha", coalition.side.BLUE)
---                 :Set_AC("F-16C_50", 2)
---     local gp = ac:Spawn()
---
---`loc` takes everything the OG did -- a point, an Airbase, a Group, a trigger
---zone table -- plus a `Poly_manager` zone and a NAME, looked up as a trigger
---zone first, then a group, then an airfield. An Airbase is what makes an
---aircraft spawn a parking start rather than an air start.
---
---With no `loc` the class is left unplaced and `:Change_location` is how it gets
---one; with no `coal` it is BLUE.
---
---The classes are documented in API/spawn.lua.
---@param action TGFB.Spawn.action  add / clone / respawn / teleport
---@param loc? TGFB.Spawn.Where
---@param coal? coalition.side  default BLUE
---@return TGFB.Spawn.Select
function Spawn.Add(action, loc, coal) end

-- Utils.Spawn.Find_in_mission is GONE. `Utils.Spawn.GET.<class>` replaces it
-- and does more: it takes a live handle as well as a name, and it hands back
-- the class the group was BUILT with when this system spawned it rather than
-- only the mission-file description. See API/spawn.lua.
--
--     Utils.Spawn.GET.Ground("Red Convoy")          -- by name
--     unit:UTILS_Get_Spawn_Template()               -- off a live handle

---What every action constructor is: hand it the fields the action cannot be
---built without, get an action OBJECT back. Calling that object builds it, and
---a missing or mistyped field is `nil, err` -- never a raised error, so one bad
---action cannot take a mission script down with it.
---
---This is the SHAPE. The exact one per action -- which arguments, which object,
---which task table -- is `TGFB.Task.fn.<action>` and `TGFB.Task.build.<action>`
---in the generated "3) Tasking_DB.lua", and that is what the tables below are
---typed with.
---@alias TGFB.Task.factory fun(...): table

---An option's constructor. The argument IS the value the option takes; which
---option it is, the constructor already carries. Per option:
---`TGFB.Task.opt.<OPTION_NAME>`.
---@alias TGFB.Task.option fun(value: any): table

---The DCS tasking system: a constructor per action, and the Mission Editor's
---own rule for which action a group may hold.
---
---An action NAME is a CONSTRUCTOR, and what it hands back is an action OBJECT.
---The fields the action cannot be built without are the call's arguments, in
---order and alone; every other field is a plain assignment onto the object.
---Calling the object builds it, into the same plain `{ id, params }` table the
---OG spawn system produced:
---
---     local T = Utils.Spawn.Task
---
---     local atk = T.AttackGroup(Group.getByName('Red CAP 1'))
---     atk.expend = 'All'
---
---     local task, err = atk()
---     if not task then env.info(err) end
---
---     group:getController():setTask(T.ComboTask{ T.CAP(), atk })
---
---Anything that TAKES a task -- `ComboTask`, `ControlledTask`, `Allows`,
---`Tasks`, and the spawn classes' `.Task:Add_task` -- takes an un-called object
---as readily as a built table and calls it for you, which is why `atk` goes
---straight into the ComboTask above. The `()` is only needed where you want the
---table itself.
---
---Hand it the THING, not the id: a field wanting a group, a unit or an airfield
---takes the live handle, its id or its name, and one wanting a point takes any
---of those as well as a vec.
---
---Constructors are keyed by the ME KEY, which is the DCS id for every action
---but the five enroute presets -- those share the id 'EngageTargets' and only
---the key tells `T.CAP` from `T.SEAD`.
---
---THE TABLES. The flat spelling above is every action at once. Beside it the
---same constructors are indexed the way the ME offers them -- by group type,
---then by `group.task`, then by action kind:
---
---     local o = T.plane.CAP.Orbit()   o.pattern = 'Race-Track'
---     T.ship.Ground_Nothing.Option.ROE(AI.Option.Naval.val.ROE.OPEN_FIRE)
---
---Those tables are built out of me_action_db.availableActions, so a key that
---is NOT there is an action the ME greys out for that combination --
---`T.plane.CAP.AttackGroup` is nil, and so is the ME's own entry for it.
---
---THE OG NAMES WIN. `ALL`, `Aircraft`, `Helicopter`, `Ground_Units`, `Ship`
---and the fourteen `T["<task>"]` keys are the Lua spawn system's own tables,
---positional call and all -- `TGFB.Task.OG.*`. Six action names go with them:
---`CAP` / `CAS` / `SEAD` / `AntiShip` / `AWACS` / `Tanker` are OG task types
---at the top level, so the flat constructor for each is reached as
---`T.action.CAP()`. `T.action` carries the whole flat set; `T.Ships`, plural,
---is the generated per-task table for the ship group.
---
---EVERY TASKING TYPE IS GENERATED into "3) Tasking_DB.lua" -- the per-task
---tables, the actions in each of them, what each constructor asks for and what
---its object then holds, and the OG surface with its own names and its own
---positional signatures. This stub only names those types on the toolbox and
---declares the calls that are not one action each. The flat spelling is
---inherited, so `T.AttackGroup(...)` completes its arguments as well as its
---name.
---@class TGFB.Utils.Spawn.Task : TGFB.Task.actions
---@field enum TGFB.Task.enum
---@field action TGFB.Task.actions          every action flat, OG names included
---@field plane TGFB.Task.plane
---@field helicopter TGFB.Task.helicopter
---@field vehicle TGFB.Task.vehicle
---@field ship TGFB.Task.ship
---@field Ships TGFB.Task.ship              per-task tables for the ship group
---@field ALL TGFB.Task.OG.ALL
---@field Aircraft TGFB.Task.OG.Aircraft
---@field Helicopter TGFB.Task.OG.Helicopter
---@field Ground_Units TGFB.Task.OG.Ground_Units
---@field Ship TGFB.Task.OG.Ship
---@field CAP TGFB.Task.OG.CAP
---@field CAS TGFB.Task.OG.CAS
---@field SEAD TGFB.Task.OG.SEAD
---@field AntiShip TGFB.Task.OG.AntiShip
---@field AWACS TGFB.Task.OG.AWACS
---@field Tanker TGFB.Task.OG.Tanker
---@field AFAC TGFB.Task.OG.AFAC
---@field Intercept TGFB.Task.OG.Intercept
---@field Transport TGFB.Task.OG.Transport
---@field Escord TGFB.Task.OG.Escord
---@field RunwayAttack TGFB.Task.OG.RunwayAttack
---@field ["Fighter Sweep"] TGFB.Task.OG.Fighter_Sweep
---@field ["Ground Attack"] TGFB.Task.OG.Ground_Attack
---@field ["Pinpoint Strike"] TGFB.Task.OG.Pinpoint_Strike
local Task = {}

---Would the Mission Editor let a group of this type, flying this task, hold
---this action? The same table the ME greys its action list from.
---
---     T.Allows('plane', 'CAP', atk)   --> false, 'CAP' admits no AttackGroup
---
---Options are the exception: they are all one DCS action, so pass the action
---itself (its `params.name` says which option it is), or the option id on its
---own -- see `Task_option_name` in the generated file.
---@param group Task_group_type
---@param task Task_type
---@param action string|TGFB.Task.any|Task_option_name  a name/key, an action (built or not), or an option id
---@return boolean|nil allowed, string|nil err
function Task.Allows(group, task, action) end

---The same table read backwards: every task this action IS valid under, for a
---group of that type.
---@param group Task_group_type
---@param action string|TGFB.Task.any|Task_option_name
---@return Task_type[]|nil tasks, string|nil err
function Task.Tasks(group, action) end

---Every action that combination admits, as the names the factories are keyed
---by. Without an action type it answers for all four.
---
---Options come back as their id NUMBER rather than a name -- they are all one
---action called 'Option', so the names would be one word repeated.
---@param group Task_group_type
---@param task Task_type
---@param of_type? integer  Task.enum.ActionType.*
---@return (string|Task_option_name)[]|nil actions, string|nil err
function Task.Actions(group, task, of_type) end

---What an action takes -- the runtime half of the generated annotation file,
---for menus that build their own input forms.
---@param name string  an action name or ME key
---@return TGFB.Task.info|nil info, string|nil err
function Task.Info(name) end

---Wrap a list of actions the way the Mission Editor does -- two counters,
---`number` the running total, `auto` on the first of each kind. This is what a
---waypoint's `task` field holds.
---
---An entry that is still an un-called action object is called for you.
---@param tasks? TGFB.Task.any[]
---@return Tasks_TaskWrapper_ComboTask
function Task.ComboTask(tasks) end

---OG `_Spawn.Wrap_tasks`, and the same function as `ComboTask`.
---@param tasks? TGFB.Task.any[]
---@return Tasks_TaskWrapper_ComboTask
function Task.Combine(tasks) end

---One task plus its start / stop conditions.
---@param task TGFB.Task.any
---@param condition? TGFB.Task.condition
---@param stopCondition? TGFB.Task.condition
---@return Tasks_TaskWrapper_ControlledTask
function Task.ControlledTask(task, condition, stopCondition) end

--#endregion

--#region injected DCS class methods ("Translate to classes")

-- Loading this module plants the OG UTILS_* helpers straight onto the DCS
-- class tables. They are declared here so the language server sees them on the
-- engine classes -- they are NOT fields of the returned module table.
--
-- The culling system plants a CULL_* set on the same tables. Those are
-- declared in API/culling.lua, on the same @class blocks -- the annotations
-- merge, so both sets complete on a Unit or a Group.

---@class Object
---@field UTILS_Safe_check fun(self: Object, level?: TGFB.Safe_Type): boolean
---@field UTILS_Get_Radar_alt fun(self: Object): number
---@field UTILS_Get_Heading fun(self: Object): number
---@field UTILS_Get_Alt fun(self: Object): number
---@field UTILS_Get_Speed fun(self: Object): number

-- The same five land on Weapon, SceneryObject and StaticObject.

---@class Unit
---@field UTILS_Get_Health fun(self: Unit): number
---@field UTILS_Get_AB fun(self: Unit): Airbase
---@field UTILS_Spawn_as_static fun(self: Unit): StaticObject|nil
---@field UTILS_Get_payload_DB fun(self: Unit): table<string, TGFB.Spawn.Mount>  keyed by pylon display name

---@class Airbase
---@field UTILS_Get_Runway_Poly fun(self: Airbase): TGFB.Runway[]
---@field UTILS_Get_AB_Circle fun(self: Airbase): vec3, number
---@field UTILS_Get_AB_Poly fun(self: Airbase): vec3, vec3[]
---@field UTILS_FILL_ALL fun(self: Airbase, quantity?: number)

---@class Warehouse
---@field UTILS_FILL_ALL fun(self: Warehouse, quantity?: number)  no quantity -> the OG default, 69420

---Group derives from Wrapped, not Object, so it gets its own set.
---@class Group
---@field UTILS_Safe_check fun(self: Group, level?: TGFB.Safe_Type): boolean
---@field UTILS_Get_Health fun(self: Group): number
---@field UTILS_Is_alive fun(self: Group): boolean
---@field UTILS_Get_avr_Point fun(self: Group): vec3
---@field UTILS_Get_Task fun(self: Group): table  the ME route table
---@field UTILS_Get_WP fun(self: Group): TGFB.Spline
---@field UTILS_Draw_Route_fill fun(self: Group, Mk_id: integer, coal: coalition.side, color: TGFB.Color, colorfill: TGFB.Color, linenbr: TGFB.LineType)
---@field UTILS_Draw_Route_line fun(self: Group, coal: coalition.side, color: TGFB.Color, linenbr: TGFB.LineType): integer[]

--#endregion

return Utils
