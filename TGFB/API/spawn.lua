---@meta
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- Utils.Spawn.Add and the four spawn classes.
--
-- Source of truth: src/Modules/Tools/modules/Spawning/Spawn.cpp
-- (Utils::Spawn::Lua::Install_classes), Spawning/include/Spawning_system.hpp
-- and Spawning/include/classes/{Aircraft,Ground,Ship,Static}.hpp.
--
-- There is no require() for this: it hangs off the toolbox, so the classes are
-- there as soon as Utils is.
--
--     local Utils = require("tgfb.Utils").setup()
--     local S     = Utils.Spawn
--
--     local ac = S.Add(S.enum.action.add, "LZ Alpha", coalition.side.BLUE)
--                 :Set_AC("F-16C_50", 2)
--
--     ac.Unit:set_skill(S.enum.Skill.HIGH)
--     ac.Payload:Set_fuel(80)
--     ac.WP:Add(target):Add(home)
--     ac.Task:Add_task(S.Task.CAP())
--
--     local gp = ac:Spawn()          -- the table it went up as: ac.GET:Get_DATA()
--
-- ---------------------------------------------------------------------------
-- THE SHAPE -- one Lua name per C++ name
-- ---------------------------------------------------------------------------
-- A class is a root plus a CONTROL OBJECT per concern, and every control method
-- hands the ROOT back, so a chain reads as one statement and crosses freely
-- between controls:
--
--     gr.Unit:Add("BTR-80", 4).WP:Add(point).Task:Set_ROE(S.enum.ROE.Ground.OPEN_FIRE)
--
--     root            what              lives on
--     ---------------------------------------------------------------
--     .Task           route actions, commands, options, the preset
--                                       Aircraft / Ground / Ship
--     .Unit           the units, or the one object      all four
--     .WP             the route         Aircraft / Ground / Ship
--     .Payload        pylons, gun, counter-measures, fuel   Aircraft
--     .Props          addProps and the magazine   Aircraft / Ground
--     .Train          the consist                 Ground
--     .Carrier        the deck and what it radiates   Ship
--     .Cargo          sling load mass and rope        Static
--     .FARP           heliport radio + the six services  Static
--     .Effect         the smoke / fire block          Static
--     .OVERWRITE      names, ids, country, raw ME data   all four
--     .GET            the only way to READ a class       all four
--     .General_Settings  hidden / late activation / rotation   all four
--     .Spawn_Settings    surface + clearance checks   Ground / Ship / Static
--
-- ---------------------------------------------------------------------------
-- COMING FROM THE OLD LUA SURFACE
-- ---------------------------------------------------------------------------
--   * The flat methods are gone: `ac:Set_fuel(80)` is `ac.Payload:Set_fuel(80)`,
--     `ac:Add_WP(p)` is `ac.WP:Add(p)`, `gp:Is_hidden()` is
--     `gp.General_Settings:Set_Hidden()`. The control is always named.
--   * `Utils.Spawn.Find_in_mission` is `Utils.Spawn.GET.<class>` -- which also
--     takes a live handle, not only a name.
--   * `Utils.Spawn.enum.action` carries the NATIVE numbers now (add = 0), not
--     the OG's 1-based ones. Name them, never write the integer.
--   * Waypoint indices are 0-BASED, like the C++: 0 is where the group starts.
--   * Instances are USERDATA. You cannot stash your own fields on one.
--   * `.Task` / `.Unit` / ... are VIEWS, but they DO keep their owner alive, so
--     holding one in a variable is safe. The two that do not are `.WP[i]` and
--     `.Unit[i]`: those point straight into the class's own vector and are
--     invalidated by adding or removing an entry -- read one, write it, drop it.
-- ---------------------------------------------------------------------------

--#region shared shapes

---Anything the spawn system takes as a location.
---
---A STRING is looked up as a trigger zone first, then as a group, then as an
---airfield -- and only the airfield arm keeps the "this is an airbase" flag,
---which is what turns an aircraft spawn into a parking start.
---
---A `TGFB.Poly` goes over by reference and is only read; it also switches the
---spawn checks on and hands them its radius (see `TGFB.Spawn.Settings`).
---@alias TGFB.Spawn.Where TGFB.VecLike|Airbase|Group|Unit|StaticObject|TGFB.TriggerZone|TGFB.Poly|string

---A distance. A bare number is METRES.
---@alias TGFB.Spawn.DistanceLike number|TGFB.Distance_Conversions

---A speed. A bare number is METRES PER SECOND.
---@alias TGFB.Spawn.SpeedLike number|TGFB.Speed_Conversions

---A time. A bare number is SECONDS.
---@alias TGFB.Spawn.TimeLike number|TGFB.Time_Conversions

---A mass. A bare number is KILOGRAMS.
---@alias TGFB.Spawn.MassLike number|TGFB.Mass_Conversions

---A unit's skill: `Utils.Spawn.enum.Skill.*`, or the DCS string table
---`AI.Skill.*` -- both are read.
---@alias TGFB.Spawn.SkillLike TGFB.Spawn.Skill|AI.Skill

---A ground waypoint's formation: `Utils.Spawn.enum.VehicleFormation.*`, or the
---DCS string table `AI.Task.VehicleFormation.*`.
---@alias TGFB.Spawn.FormationLike TGFB.Spawn.VehicleFormation|AI.Task.VehicleFormation

---Radio modulation: `Utils.Spawn.enum.Modulation.*`, the DCS table
---`radio.modulation.*`, or 'AM' / 'FM'.
---@alias TGFB.Spawn.ModulationLike TGFB.Spawn.Modulation|radio.modulation|'AM'|'FM'

---`group.task`: the ME spelling ('Antiship Strike'), the identifier form the
---enum table is keyed by (`Antiship_Strike`), or the native integer.
---@alias TGFB.Spawn.TaskingLike string|integer

-- The four below mirror a DCS table exactly -- same keys, same values -- so
-- either spelling passes. The DCS name is the one to reach for in your own
-- annotations; the mirror is there for the GUI and hooks states, where the DCS
-- table does not exist at all.

---A surface: `Utils.Spawn.enum.SurfaceType.*` or `land.SurfaceType.*`.
---@alias TGFB.Spawn.SurfaceLike TGFB.Spawn.SurfaceType|land.SurfaceType

---A smoke / fire preset: `Utils.Spawn.enum.Effect.*` or `Enum_BigSmokePreset`.
---@alias TGFB.Spawn.EffectLike TGFB.Spawn.Effect|Enum_BigSmokePreset

---A unit category: `Utils.Spawn.enum.Category.*` or `Unit.Category.*`.
---@alias TGFB.Spawn.CategoryLike TGFB.Spawn.Category|Unit.Category

---A warehouse fuel: `Utils.Spawn.enum.Liquid.*` or DCS's `liquidType`.
---@alias TGFB.Spawn.LiquidLike TGFB.Spawn.Liquid|liquidType

---The six switches a carrier deck and a FARP both carry. Keys left out keep
---whatever they had -- this is a patch, not a replacement.
---@class TGFB.Spawn.Services
---@field allowHotStart? boolean
---@field unlimitedMunitions? boolean
---@field dynamicSpawn? boolean
---@field unlimitedAircrafts? boolean
---@field unlimitedFuel? boolean
---@field dynamicCargo? boolean

---A carrier's block: the six services, plus the two multi-crew stations.
---@class TGFB.Spawn.Carrier_options : TGFB.Spawn.Services
---@field allowAirboss? boolean
---@field allowLso? boolean
---@field passwordAirboss? string  the PLAIN word; it is hashed when the table is written
---@field passwordLso? string
---@field Supercarrier? boolean    read-only on the way out: is the air wing open

---One store on one pylon. `Type` has to be the aircraft's own type name -- a
---mount from another airframe is refused.
---@class TGFB.Spawn.Mount
---@field CLSID string
---@field Pylon integer
---@field Type string

---One entry of an airframe's addProps table.
---@class TGFB.Spawn.Prop
---@field Id string
---@field Type string
---@field Default boolean|number|string
---@field Player_only? boolean
---@field Options? table<string, boolean|number|string>

---An addProps / ammo value. The ME writes one of these three and nothing else.
---@alias TGFB.Spawn.Value boolean|number|string

---Where a static rides.
---@class TGFB.Spawn.Link
---@field Unit_id integer   a UNIT id, never a group's
---@field Offset TGFB.Vec   2D, in the CARRIER's frame
---@field Heading? number   degrees relative to the carrier; absent = keep facing

--#endregion

--#region the ME tables

-- What `:Spawn()` pushes and `.GET:Get_DATA()` hands back: the Mission Editor's
-- own group / static table, key for key, as the class writes it
-- (DATA/Convert_*.cpp).
--
-- These are DESCRIPTIONS, not handles -- a plain table you may read, diff,
-- serialise or hand to coalition.addGroup yourself. Not (exact): a table parsed
-- back out of env.mission carries the keys the editor wrote that the class has
-- no field for, and those are still yours to read.
--
-- The waypoint / task types come out of "3) Tasking_DB.lua" -- a route point is
-- a tasking wrapper, so `TGFB.ME.Waypoint` is generated there beside the
-- actions that hang off it, and a point's `task` completes as those actions.

---@class TGFB.ME.Route
---@field points TGFB.ME.Waypoint[]
---@field routeRelativeTOT boolean
---@field spans? table  road segments; ground groups only, and DCS refills them

---An aircraft's callsign. Array part is {sign, flight, unit}, `name` the word
---the radio says.
---@class TGFB.ME.Callsign
---@field [1] integer
---@field [2] integer
---@field [3] integer
---@field name string

---@class TGFB.ME.Pylon
---@field CLSID string
---@field num integer
---@field settings? table<string, TGFB.Spawn.Value>

---@class TGFB.ME.Payload
---@field fuel number   kg, not percent -- the class converts
---@field flare number
---@field chaff number
---@field gun number    percent
---@field ammo_type integer
---@field pylons table<integer, TGFB.ME.Pylon>
---@field restricted? table<integer, string[]>  pylon -> CLSIDs barred there

---One radio preset page. Written for Player / Client slots only.
---@class TGFB.ME.Radio_preset
---@field id integer
---@field channels table<integer, number>
---@field channelsNames table<integer, string>
---@field modulations table<integer, integer>

---@class TGFB.ME.Unit.Aircraft
---@field unitId integer
---@field name string
---@field type string
---@field skill AI.Skill
---@field onboard_num string
---@field hardpoint_racks boolean
---@field alt_type Task_altitude_from
---@field speed number
---@field heading number  radians
---@field psi number      radians -- the value that actually rotates the plane (-heading)
---@field civil_plane boolean
---@field x number
---@field y number
---@field alt number
---@field ropeLength? number  helicopter external cargo
---@field livery_id? string   absent = the type's default skin
---@field AddPropAircraft? table<string, TGFB.Spawn.Value>
---@field callsign TGFB.ME.Callsign
---@field parking? string
---@field parking_id? string
---@field parking_landing? string
---@field parking_landing_id? string
---@field payload TGFB.ME.Payload
---@field Radio? table<integer, TGFB.ME.Radio_preset>

---A flight, as the mission file holds one.
---@class TGFB.ME.Group.Aircraft
---@field groupId integer
---@field name string
---@field x number
---@field y number
---@field start_time number
---@field task Task_type
---@field taskSelected boolean
---@field hidden boolean
---@field uncontrolled boolean     the ME's `uncontrolled` -- parked cold
---@field lateActivation boolean
---@field hiddenOnPlanner boolean
---@field hiddenOnMFD boolean
---@field dynSpawnTemplate boolean
---@field tasks table  always empty: a group's actions live on its waypoints
---@field radioSet boolean
---@field frequency? number
---@field modulation? integer
---@field communication? boolean
---@field password? string
---@field callname? integer
---@field condition? string   the group's spawn condition, as Lua text
---@field probability? number
---@field route TGFB.ME.Route
---@field units TGFB.ME.Unit.Aircraft[]
---@field INUFixPoints? { index: integer, x: number, y: number }[]
---@field NavTargetPoints? { index: integer, x: number, y: number, text_comment: string }[]

---@class TGFB.ME.Unit.Vehicle
---@field unitId integer
---@field name string
---@field type string
---@field skill AI.Skill
---@field heading number  radians
---@field playerCanDrive boolean
---@field coldAtStart boolean
---@field x number
---@field y number
---@field livery_id? string
---@field ammo? table<string, TGFB.Spawn.Value>
---@field AddPropVehicle? table<string, TGFB.Spawn.Value>
---@field frequency? number   EPLRS / CA capable vehicles
---@field modulation? integer
---@field wagons? string[]    trains only -- the consist, on the locomotive
---@field linksSources? integer[]    unit ids this one needs (a launcher's radar)
---@field linksConsumers? integer[]  unit ids hanging off this one

---A ground group.
---@class TGFB.ME.Group.Vehicle
---@field groupId integer
---@field name string
---@field x number
---@field y number
---@field start_time number
---@field task Task_type
---@field taskSelected boolean
---@field hidden boolean
---@field visible boolean          VISIBLE before activation
---@field lateActivation boolean
---@field uncontrollable boolean   the ME's `uncontrollable` -- GAME MASTER only
---@field manualHeading boolean
---@field hiddenOnPlanner boolean
---@field hiddenOnMFD boolean
---@field tasks table  always empty
---@field condition? string
---@field probability? number
---@field route TGFB.ME.Route
---@field units TGFB.ME.Unit.Vehicle[]

---The Supercarrier module's air wing. Written on a CVN / Stennis hull and on no
---other -- its presence IS the flag.
---@class TGFB.ME.Air_wing
---@field name string
---@field current_air_squadron_name string
---@field air_squadrons { name: string, groups: table<integer, integer[]> }[]

---@class TGFB.ME.Unit.Ship
---@field unitId integer
---@field name string
---@field type string
---@field skill AI.Skill
---@field heading number  radians
---@field x number
---@field y number
---@field livery_id? string
---@field ammo? table<string, TGFB.Spawn.Value>
---@field frequency? number
---@field modulation? integer
---@field allowHotStart? boolean       carriers only -- the six services
---@field unlimitedMunitions? boolean
---@field dynamicSpawn? boolean
---@field unlimitedAircrafts? boolean
---@field unlimitedFuel? boolean
---@field dynamicCargo? boolean
---@field allowAirboss? boolean
---@field allowLso? boolean
---@field passwordAirboss? string      hashed on the way out
---@field passwordLso? string
---@field Supercarrier? TGFB.ME.Air_wing

---A naval group. Its own table -- the same exporter writes it and a vehicle
---group, but the carrier block and a waypoint's depth are the ship's alone.
---@class TGFB.ME.Group.Ship
---@field groupId integer
---@field name string
---@field x number
---@field y number
---@field start_time number
---@field task Task_type
---@field taskSelected boolean
---@field hidden boolean
---@field visible boolean
---@field lateActivation boolean
---@field uncontrollable boolean
---@field manualHeading boolean
---@field hiddenOnPlanner boolean
---@field hiddenOnMFD boolean
---@field tasks table  always empty
---@field condition? string
---@field probability? number
---@field route TGFB.ME.Route
---@field units TGFB.ME.Unit.Ship[]

---What a warehouse-backed static starts stocked with -- a FARP, a warehouse, a
---supply container. Absent on everything else, and absent is not empty: an
---empty one is a warehouse somebody deliberately emptied.
---@class TGFB.ME.Resources
---@field aircrafts? table<string, { amount: number }>
---@field weapons? table<string, { amount: number }>
---@field gasoline? { amount: number }
---@field diesel? { amount: number }
---@field methanol_mixture? { amount: number }
---@field jet_fuel? { amount: number }

---A static object. Its own table -- a static is a unit and a group at once,
---which is why it carries both ids and one name serves both.
---@class TGFB.ME.Static
---@field groupId integer
---@field unitId integer
---@field name string
---@field type string
---@field shape_name string
---@field category string
---@field heading number  radians
---@field dead boolean
---@field hidden boolean
---@field hiddenOnPlanner boolean
---@field hiddenOnMFD boolean
---@field x number
---@field y number
---@field livery_id? string
---@field allowHotStart? boolean       FARPs only -- and a FARP writes NO effect
---@field unlimitedMunitions? boolean  or cargo keys at all
---@field dynamicSpawn? boolean
---@field unlimitedAircrafts? boolean
---@field unlimitedFuel? boolean
---@field dynamicCargo? boolean
---@field heliport_callsign_id? integer
---@field heliport_frequency? number
---@field heliport_modulation? integer
---@field grassairfield_callsign_id? integer  a grass strip writes the same three
---@field grassairfield_frequency? number     under its own prefix
---@field grassairfield_modulation? integer
---@field effectPreset? TGFB.Spawn.EffectLike
---@field effectTransparency? number
---@field effectCourse? number
---@field effectLenghtLine? number  ME spelling
---@field effectRadius? number
---@field mass? number       kg; its presence IS canCargo
---@field canCargo? boolean
---@field lenghtRope? number  ME spelling
---@field lenght? number      a fence line, a conveyor -- ME spelling
---@field rate? number
---@field cargo? number       0-100, how deep a boat parked as a static floats
---@field resourcePayload? TGFB.ME.Resources
---@field linkUnit? integer   the unit this static rides on
---@field linkOffset? boolean
---@field offsets? { x: number, y: number, angle: number }

---The dynamic-slot table pushed into the GUI state instead of a group. Not an
---ME table at all: DCS.create_client_aircraft reads it, and its key set is its
---own.
---@class TGFB.ME.Slot
---@field userId integer
---@field coalitionId coalition.side
---@field coalition 'red'|'blue'|'neutral'
---@field typeLA string  the airframe type name
---@field category Task_group_type
---@field localizedUnitTypeName string
---@field boardNumber string
---@field liveryEntry string
---@field isHot boolean
---@field isInAir boolean
---@field airdromeId integer  0 for an air start
---@field isAirdrome boolean
---@field localizedAirbaseName string
---@field nickName string  an air start hides "{x = .., y = ..}" in here -- the GUI side parses it back out; there is no other field for it
---@field numFuel number
---@field numFlare number
---@field numChaff number
---@field gun number
---@field ammoType integer
---@field pylons table<integer, TGFB.ME.Slot.Pylon>
---@field addProps { pylons: table<integer, TGFB.ME.Slot.Pylon>, unitTemplate: { AddPropAircraft: table<string, TGFB.Spawn.Value>? } }

---A slot's pylon. The ME's own, plus the `count` the GUI wants.
---@class TGFB.ME.Slot.Pylon : TGFB.ME.Pylon
---@field count integer  0 for an empty pylon, else 1

--#endregion

--#region MASTER

---What every spawn class carries. The fields are public members on the C++
---side, so they are plain fields here -- but `Change_location` is the one that
---does work, and a bare `Location = point` skips all of it.
---@class TGFB.Spawn.Master
---@field Name string
local Master = {}

---Move the spawn. Everything `loc` accepts is in `TGFB.Spawn.Where`.
---
---This re-bases the retry circle and puts back whatever a zone took over: a
---zone is the one location that WRITES the spawn checks, so moving a class into
---a zone and then out to a plain point does not leave it spawning with the RNG
---the zone turned on.
---
---`offset` says what happens to the route it finds. The classes that have no
---route (Static) ignore it.
---@param loc TGFB.Spawn.Where
---@param offset? TGFB.Spawn.Route_offset  default Start
---@return self
function Master:Change_location(loc, offset) end

---The airfield the location resolved to, when it landed on one.
---@return Airbase|nil
function Master:Get_Airbase() end

---The roster this class is holding: unit id -> unit name. A snapshot -- writing
---to it changes nothing, `.OVERWRITE:Set_IDS` is the way in.
---@return table<integer, string>
function Master:Childs() end

--#endregion

--#region Selection

---What `Utils.Spawn.Add` hands back: the action, the place and the side,
---waiting for a class to apply them to. It decides nothing -- the `Set_*`
---chained onto it is what chooses the class and fills in the category.
---@class TGFB.Spawn.Select
local Select = {}

---An aircraft or helicopter flight.
---
---`tasking` is `group.task` as the Mission Editor spells it, and it also
---decides which actions `.Task:Add_task` will accept without a warning.
---@param typename string   a DCS type name (Utils.Spawn.Unit_DB.ALL)
---@param quan? integer     how many, default 1
---@param tasking? TGFB.Spawn.TaskingLike
---@return TGFB.Spawn.Aircraft
function Select:Set_AC(typename, quan, tasking) end

---A static object: a structure, a FARP, cargo, a smoke / fire effect.
---@param typename string   a DCS type name
---@param heading? number   degrees, default 0
---@return TGFB.Spawn.Static
function Select:Set_Static(typename, heading) end

---A naval group, EMPTY. Add the hulls with `.Unit:Add(...)`.
---@return TGFB.Spawn.Ship
function Select:Set_Ship() end

---A ground group, EMPTY. Add the vehicles with `.Unit:Add(...)`, or the whole
---train with `.Train:Add_train(...)`.
---@return TGFB.Spawn.Ground
function Select:Set_Ground() end

---Clone / respawn / teleport an existing group or static. Not valid with the
---`add` action -- that one has nothing to copy.
---
---Unlike the OG (which handed this to mist and so read the LIVE group, losing
---everything DCS does not expose back), the source's own spawn CLASS is
---recovered -- from what this system spawned it with, else rebuilt out of
---env.mission -- and re-run. A clone is a copy of the DESCRIPTION, not of the
---wreckage, and no mist has to be loaded.
---
---`respawn` and `teleport` keep the source's ids, so the group comes back as
---itself and addGroup REPLACES it; `clone` draws a fresh set.
---
---A NAME is looked up as a group first, then as a static: a mission may carry
---both under one name, and losing a whole flight is the worse mistake. Hand the
---StaticObject over yourself when you mean the other half of such a pair.
---@param from Group|StaticObject|string
---@return Group|StaticObject|nil
function Select:Copy_from(from) end

--#endregion

--#region General_Settings

---hidden / late activation / the two "uncontrol" flags / the group rotation.
---
---The READERS are here, because they answer the same way for all four classes.
---The setters are not: every one of them hands the CLASS back, so they live on
---the class's OWN copy of this control -- `TGFB.Spawn.Aircraft.General_Settings`
---and the three beside it, one per spawn class exactly as the C++ binds one
---metatable per owner. That is what keeps a chain running on through the class
---it started on instead of widening to all four.
---@class TGFB.Spawn.General
local General = {}

---@return boolean
function General:Is_Late_activation() end

---The ME's `uncontrolled`: an aircraft parked with its engines cold until
---something gives it a Start command.
---@return boolean
function General:Is_Engines_off() end

---The ME's `uncontrollable`, which is NOT the one above: whether the Game
---Master seat may take the group over. A vehicle and a ship carry only this
---one, an aircraft carries both.
---@return boolean
function General:Is_GM_locked() end

---@return boolean
function General:Is_Hidden() end

---@return boolean
function General:Is_Hidden_on_planner() end

---@return boolean
function General:Is_Hidden_on_MFD() end

---@return TGFB.Vec
function General:Get_rotation_point() end

---A flight's general settings. Every setter hands the AIRCRAFT back.
---@class TGFB.Spawn.Aircraft.General_Settings : TGFB.Spawn.General
local AC_General = {}

---@param val? boolean  default true
---@return TGFB.Spawn.Aircraft
function AC_General:Set_Late_activation(val) end

---The ME's `uncontrolled`: parked cold until something starts it.
---@param val? boolean  default true
---@return TGFB.Spawn.Aircraft
function AC_General:Set_Engines_off(val) end

---The ME's `uncontrollable`: whether the Game Master seat may take it over.
---@param val? boolean  default true
---@return TGFB.Spawn.Aircraft
function AC_General:Set_GM_locked(val) end

---@param val? boolean  default true
---@return TGFB.Spawn.Aircraft
function AC_General:Set_Hidden(val) end

---@param val? boolean  default true
---@return TGFB.Spawn.Aircraft
function AC_General:Set_Hidden_on_planner(val) end

---@param val? boolean  default true
---@return TGFB.Spawn.Aircraft
function AC_General:Set_Hidden_on_MFD(val) end

---Turn the whole formation about `point` -- the flight's own average point when
---none is named.
---@param degrees? number  default 0
---@param point? TGFB.VecLike
---@return TGFB.Spawn.Aircraft
function AC_General:Rotate(degrees, point) end

---@param point TGFB.VecLike
---@return TGFB.Spawn.Aircraft
function AC_General:Set_rotation_point(point) end

---A ground group's general settings. Every setter hands the GROUND class back.
---@class TGFB.Spawn.Ground.General_Settings : TGFB.Spawn.General
local GR_General = {}

---@param val? boolean  default true
---@return TGFB.Spawn.Ground
function GR_General:Set_Late_activation(val) end

---Taken and held, but a ground group's table carries no `uncontrolled` key:
---`uncontrollable` is the only one of the pair it writes, and that one is
---`Set_GM_locked`.
---@param val? boolean  default true
---@return TGFB.Spawn.Ground
function GR_General:Set_Engines_off(val) end

---The ME's `uncontrollable`: whether the Game Master seat may take it over.
---@param val? boolean  default true
---@return TGFB.Spawn.Ground
function GR_General:Set_GM_locked(val) end

---@param val? boolean  default true
---@return TGFB.Spawn.Ground
function GR_General:Set_Hidden(val) end

---@param val? boolean  default true
---@return TGFB.Spawn.Ground
function GR_General:Set_Hidden_on_planner(val) end

---@param val? boolean  default true
---@return TGFB.Spawn.Ground
function GR_General:Set_Hidden_on_MFD(val) end

---Turn the whole formation about `point` -- the group's own average point when
---none is named.
---@param degrees? number  default 0
---@param point? TGFB.VecLike
---@return TGFB.Spawn.Ground
function GR_General:Rotate(degrees, point) end

---@param point TGFB.VecLike
---@return TGFB.Spawn.Ground
function GR_General:Set_rotation_point(point) end

---A naval group's general settings. Every setter hands the SHIP class back.
---@class TGFB.Spawn.Ship.General_Settings : TGFB.Spawn.General
local SH_General = {}

---@param val? boolean  default true
---@return TGFB.Spawn.Ship
function SH_General:Set_Late_activation(val) end

---Taken and held, but a naval group's table carries no `uncontrolled` key:
---`uncontrollable` is the only one of the pair it writes, and that one is
---`Set_GM_locked`.
---@param val? boolean  default true
---@return TGFB.Spawn.Ship
function SH_General:Set_Engines_off(val) end

---The ME's `uncontrollable`: whether the Game Master seat may take it over.
---@param val? boolean  default true
---@return TGFB.Spawn.Ship
function SH_General:Set_GM_locked(val) end

---@param val? boolean  default true
---@return TGFB.Spawn.Ship
function SH_General:Set_Hidden(val) end

---@param val? boolean  default true
---@return TGFB.Spawn.Ship
function SH_General:Set_Hidden_on_planner(val) end

---@param val? boolean  default true
---@return TGFB.Spawn.Ship
function SH_General:Set_Hidden_on_MFD(val) end

---Turn the whole formation about `point` -- the group's own average point when
---none is named.
---@param degrees? number  default 0
---@param point? TGFB.VecLike
---@return TGFB.Spawn.Ship
function SH_General:Rotate(degrees, point) end

---@param point TGFB.VecLike
---@return TGFB.Spawn.Ship
function SH_General:Set_rotation_point(point) end

---A static's general settings. Every setter hands the STATIC class back.
---
---`hidden` / `hiddenOnPlanner` / `hiddenOnMFD` and the rotation are the ones
---that mean something here. The three control flags are inherited and take the
---call, but a static's table is written from none of them: `lateActivation`,
---`uncontrolled` and `uncontrollable` all mean nothing without a controller,
---and a static has none.
---@class TGFB.Spawn.Static.General_Settings : TGFB.Spawn.General
local ST_General = {}

---Taken and held, never written: a static has no controller to activate.
---@param val? boolean  default true
---@return TGFB.Spawn.Static
function ST_General:Set_Late_activation(val) end

---Taken and held, never written: a static has no engines.
---@param val? boolean  default true
---@return TGFB.Spawn.Static
function ST_General:Set_Engines_off(val) end

---Taken and held, never written: there is nothing for the Game Master seat to
---take over.
---@param val? boolean  default true
---@return TGFB.Spawn.Static
function ST_General:Set_GM_locked(val) end

---@param val? boolean  default true
---@return TGFB.Spawn.Static
function ST_General:Set_Hidden(val) end

---@param val? boolean  default true
---@return TGFB.Spawn.Static
function ST_General:Set_Hidden_on_planner(val) end

---@param val? boolean  default true
---@return TGFB.Spawn.Static
function ST_General:Set_Hidden_on_MFD(val) end

---Turn the object about `point` -- its own position when none is named.
---@param degrees? number  default 0
---@param point? TGFB.VecLike
---@return TGFB.Spawn.Static
function ST_General:Rotate(degrees, point) end

---@param point TGFB.VecLike
---@return TGFB.Spawn.Static
function ST_General:Set_rotation_point(point) end

--#endregion

--#region Spawn_Settings

---Where a ground-bound spawn is allowed to land, and what to do when the point
---it was given will not do.
---
---With the checks ON, the point is tested for surface type and for objects
---within `Object_Check_radius`; a failure re-rolls somewhere inside
---`Max_Deviation_radius`, up to `Max_attempts` times. `set_force_spawn` decides
---what happens after the last attempt: spawn anyway (default) or give up.
---
---Aircraft carry none of this -- they spawn onto parking or in the air. A hull
---wants WATER and SHALLOW_WATER and nothing sets those for it: the checks are
---off until you turn them on.
---
---Handing `.Change_location` a `TGFB.Poly` writes three of these for you (the
---zone radius, checks on, force off) and the NEXT `.Change_location` puts them
---back.
---
---The READERS are here. The setters live on the class's OWN copy of this
---control -- `TGFB.Spawn.Ground.Spawn_Settings` and the two beside it -- because
---each hands its own class back, exactly as the C++ binds one metatable per
---owner.
---@class TGFB.Spawn.Settings
local Settings = {}

---@return boolean
function Settings:is_Spawn_checks_active() end

---The whole block as a plain table. Both radii come back in METRES.
---@return { Surface_checks: TGFB.Spawn.SurfaceType[], Object_check_radius: number, Max_Random_Deviation: number, Max_attempts: integer, Enable: boolean, Force_spawn: boolean }
function Settings:Get() end

---A ground group's spawn checks. Every setter hands the GROUND class back.
---@class TGFB.Spawn.Ground.Spawn_Settings : TGFB.Spawn.Settings
local GR_Settings = {}

---@param ground_type TGFB.Spawn.SurfaceLike
---@return TGFB.Spawn.Ground
function GR_Settings:Add_Surface_check(ground_type) end

---@return TGFB.Spawn.Ground
function GR_Settings:Clear_Surface_checks() end

---@param active? boolean  default true
---@return TGFB.Spawn.Ground
function GR_Settings:Activate_Spawn_checks(active) end

---Spawn anyway once the attempts run out.
---@param active? boolean  default true
---@return TGFB.Spawn.Ground
function GR_Settings:set_force_spawn(active) end

---@param radius TGFB.Spawn.DistanceLike  default half a nautical mile
---@return TGFB.Spawn.Ground
function GR_Settings:Object_Check_radius(radius) end

---How far a re-roll may move the spawn.
---@param radius TGFB.Spawn.DistanceLike  default 1 NM
---@return TGFB.Spawn.Ground
function GR_Settings:Max_Deviation_radius(radius) end

---@param attempts? integer  default 1
---@return TGFB.Spawn.Ground
function GR_Settings:Max_attempts(attempts) end

---A naval group's spawn checks. Every setter hands the SHIP class back.
---
---A hull wants WATER and SHALLOW_WATER and nothing sets those for it: the
---checks are off until you turn them on.
---@class TGFB.Spawn.Ship.Spawn_Settings : TGFB.Spawn.Settings
local SH_Settings = {}

---@param ground_type TGFB.Spawn.SurfaceLike
---@return TGFB.Spawn.Ship
function SH_Settings:Add_Surface_check(ground_type) end

---@return TGFB.Spawn.Ship
function SH_Settings:Clear_Surface_checks() end

---@param active? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Settings:Activate_Spawn_checks(active) end

---Spawn anyway once the attempts run out.
---@param active? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Settings:set_force_spawn(active) end

---@param radius TGFB.Spawn.DistanceLike  default half a nautical mile
---@return TGFB.Spawn.Ship
function SH_Settings:Object_Check_radius(radius) end

---How far a re-roll may move the spawn.
---@param radius TGFB.Spawn.DistanceLike  default 1 NM
---@return TGFB.Spawn.Ship
function SH_Settings:Max_Deviation_radius(radius) end

---@param attempts? integer  default 1
---@return TGFB.Spawn.Ship
function SH_Settings:Max_attempts(attempts) end

---A static's spawn checks. Every setter hands the STATIC class back.
---@class TGFB.Spawn.Static.Spawn_Settings : TGFB.Spawn.Settings
local ST_Settings = {}

---@param ground_type TGFB.Spawn.SurfaceLike
---@return TGFB.Spawn.Static
function ST_Settings:Add_Surface_check(ground_type) end

---@return TGFB.Spawn.Static
function ST_Settings:Clear_Surface_checks() end

---@param active? boolean  default true
---@return TGFB.Spawn.Static
function ST_Settings:Activate_Spawn_checks(active) end

---Spawn anyway once the attempts run out.
---@param active? boolean  default true
---@return TGFB.Spawn.Static
function ST_Settings:set_force_spawn(active) end

---@param radius TGFB.Spawn.DistanceLike  default half a nautical mile
---@return TGFB.Spawn.Static
function ST_Settings:Object_Check_radius(radius) end

---How far a re-roll may move the spawn.
---@param radius TGFB.Spawn.DistanceLike  default 1 NM
---@return TGFB.Spawn.Static
function ST_Settings:Max_Deviation_radius(radius) end

---@param attempts? integer  default 1
---@return TGFB.Spawn.Static
function ST_Settings:Max_attempts(attempts) end

--#endregion

--#region Aircraft

---A flight of aircraft or helicopters.
---@class TGFB.Spawn.Aircraft : TGFB.Spawn.Master
---@field Task TGFB.Spawn.Aircraft.Task        route actions, commands, options, the task preset
---@field Payload TGFB.Spawn.Aircraft.Payload  pylons, gun, counter-measures, fuel
---@field Props TGFB.Spawn.Aircraft.Props      the airframe's addProps
---@field WP TGFB.Spawn.Aircraft.WP            the route
---@field Unit TGFB.Spawn.Aircraft.Unit        skill, livery, callsign, radio, board number
---@field OVERWRITE TGFB.Spawn.Aircraft.OVERWRITE
---@field GET TGFB.Spawn.Aircraft.GET
---@field General_Settings TGFB.Spawn.Aircraft.General_Settings
local Aircraft = {}

---Put the flight in the mission.
---
---With a Player a DYNAMIC SLOT is created in the GUI state instead of a group,
---so DCS hands back no handle -- what comes back is whether the slot was
---pushed. `heading` (degrees) and `speed` (m/s) are the slot's, and mean
---nothing without one.
---
---The group and nothing else. For the table it went up as, ask `.GET:Get_DATA()`;
---the slot table is built inside Spawn() and is not handed back at all.
---@param player? TGFB.Player
---@param heading? number
---@param speed? number
---@return Group|boolean|nil result  the group, or (with a player) whether the slot was pushed
function Aircraft:Spawn(player, heading, speed) end

---A copy of the class.
---
---`strict` hands back one that SPAWNS THE TABLE IT WAS PARSED FROM, whole -- a
---respawn. Without it the copy is rebuilt out of the builders instead, so
---`:Change_location` and every other call on it means something again.
---@param strict? boolean  default false
---@return TGFB.Spawn.Aircraft
function Aircraft:COPY(strict) end

--#endregion

--#region Aircraft.Task

---Route actions, commands, options and the task preset.
---
---`WP` is the waypoint INDEX and is 0-BASED, like the C++: 0 is where the
---flight starts. A route that is still empty gets the point every task would
---have gone on anyway; an index past the end lands on the last point and says
---so in the log.
---@class TGFB.Spawn.Aircraft.Task
local AC_Task = {}

---Add an action to a waypoint's action list.
---
---Takes a `Utils.Spawn.Task` action -- built, or the object straight from the
---constructor, which is called for you -- and reads it back into the action it
---came from. It is then checked against the ME's availability table for this
---group's `group.task` -- a mismatch is a warning in the log, not a refusal.
---@param task TGFB.Task.any  from a Task constructor
---@param WP? integer  0-based waypoint index, default 0
---@return TGFB.Spawn.Aircraft
function AC_Task:Add_task(task, WP) end

---A command on a waypoint -- the same list as Add_task with a Command action.
---@param command TGFB.Task.any  a Command action, built or not
---@param WP? integer  0-based, default 0
---@return TGFB.Spawn.Aircraft
function AC_Task:Set_command(command, WP) end

---An AI option on the first waypoint.
---
---A nameless option is dropped with a log line: an Option with no name in the
---group data makes the whole spawn fail.
---@param option AI.Option.id|Task_option_name  the id, or the ME's own name for it
---@param value boolean|number|string
---@return TGFB.Spawn.Aircraft
function AC_Task:Set_Option(option, value) end

---Set `group.task` -- what the flight is there to do, and what decides which
---actions the ME offers it.
---@param tasking TGFB.Spawn.TaskingLike
---@return TGFB.Spawn.Aircraft
function AC_Task:Set_Preset(tasking) end

---Would the ME offer this for this group's task? Takes an action table, or an
---option id and its value -- the two things the ME filters separately.
---@param what TGFB.Task.any|AI.Option.id
---@param value? boolean|number|string  options only
---@return boolean
function AC_Task:Allows(what, value) end

--#endregion

--#region Aircraft.Payload

---Pylons, gun, counter-measures and fuel, all validated against the live
---payload DB: a store that does not fit the pylon, or belongs to another
---airframe, is refused with a line in the log rather than sent to DCS.
---@class TGFB.Spawn.Aircraft.Payload
local AC_Payload = {}

---Hang a store, or a whole array of them. `mirror` repeats each on the pylon
---the same distance from the other wingtip -- the OG's `(count + 1) - Pylon`.
---@param weapon TGFB.Spawn.Mount|TGFB.Spawn.Mount[]
---@param mirror? boolean  default false
---@return TGFB.Spawn.Aircraft
function AC_Payload:Add_weapon(weapon, mirror) end

---@param pylon integer|TGFB.Spawn.Mount
---@return TGFB.Spawn.Aircraft
function AC_Payload:Clear_pylon(pylon) end

---@return TGFB.Spawn.Aircraft
function AC_Payload:Clear_all() end

---@param ammo_type integer  one of `:Ammo_types()`
---@param fill? number       percent
---@return TGFB.Spawn.Aircraft
function AC_Payload:set_gun(ammo_type, fill) end

---Counter-measures are ONE magazine split between the two: filling flare to 70
---leaves chaff 30.
---@param which TGFB.Spawn.Counter|'chaff'|'flare'
---@param fill number   percent
---@param force? boolean  default false
---@return TGFB.Spawn.Aircraft
function AC_Payload:set_counter(which, fill, force) end

---Fuel as a PERCENT of what the airframe can hold.
---@param percent number  0..100
---@return TGFB.Spawn.Aircraft
function AC_Payload:Set_fuel(percent) end

---The same tank said in weight rather than in percent -- clamped to the maximum.
---@param fuel TGFB.Spawn.MassLike
---@return TGFB.Spawn.Aircraft
function AC_Payload:Set_fuel_mass(fuel) end

---How many pylons this airframe has.
---@return integer
function AC_Payload:Pylon_count() end

---Every store the DB lists, keyed by its name. No argument is the whole
---airframe; a pylon number or name narrows it.
---@param pylon? integer|string
---@return table<string, TGFB.Spawn.Mount>
function AC_Payload:Available(pylon) end

---The gun ammunition this airframe offers: name -> source index.
---@return table<string, integer>
function AC_Payload:Ammo_types() end

---Maximum internal fuel.
---@return TGFB.Mass_Conversions
function AC_Payload:Max_fuel() end

--#endregion

--#region Aircraft.Props

---The airframe's addProps -- the per-module switches the ME shows under
---"Additional properties".
---@class TGFB.Spawn.Aircraft.Props
local AC_Props = {}

---@param id string|TGFB.Spawn.Prop  a property id, or the DB's prop table
---@param value TGFB.Spawn.Value
---@return TGFB.Spawn.Aircraft
function AC_Props:Set(id, value) end

---Back to the DB defaults.
---@return TGFB.Spawn.Aircraft
function AC_Props:Reset() end

---Every property this airframe carries, keyed by id.
---@return table<string, TGFB.Spawn.Prop>
function AC_Props:Available() end

---@param id string
---@return boolean
function AC_Props:Has(id) end

--#endregion

--#region Aircraft.WP

---One waypoint of a flight's route. A LIVE pointer into the class's own route:
---adding or removing a waypoint invalidates it, so read one, write it, drop it.
---@class TGFB.Spawn.Aircraft.WP_info
---@field Location TGFB.Vec
---@field Alt_Type TGFB.Spawn.AltitudeType
---@field Landing Airbase|nil          only the last point carries one
---@field speed TGFB.Speed_Conversions|nil  nil = the class speed
---@field type TGFB.Spawn.Waypoint_type|nil
---@field action TGFB.Spawn.Waypoint_action|nil
---@field Name string|nil
---@field ETA number|nil               seconds
local AC_WP_info = {}

---The point's action list as the table DCS reads, or nil when it has none.
---@return table|nil
function AC_WP_info:Get_task() end

---Put one action on this point. Opens the action list when the point has none.
---@param task TGFB.Task.any
function AC_WP_info:Add_task(task) end

---The route. The first point is where the flight starts; a class with no route
---at all starts on its own location.
---
---Indexing is 0-BASED and past the end is nil: `ac.WP[0]` is the first point.
---@class TGFB.Spawn.Aircraft.WP : { [integer]: TGFB.Spawn.Aircraft.WP_info }
local AC_WP = {}

---Append a waypoint, or a whole route.
---@param where TGFB.VecLike|TGFB.SplineLike
---@return TGFB.Spawn.Aircraft
function AC_WP:Add(where) end

---@param idx integer  0-based
---@return TGFB.Spawn.Aircraft
function AC_WP:Remove(idx) end

---@return TGFB.Spawn.Aircraft
function AC_WP:Clear() end

---Land the flight at this airfield on its last waypoint.
---@param AB Airbase|string
---@return TGFB.Spawn.Aircraft
function AC_WP:Add_landing(AB) end

---How many points the route holds. `#ac.WP` is the same number.
---@return integer
function AC_WP:Count() end

--#endregion

--#region Aircraft.Unit

---The airframe itself: skill, livery, board number, callsign, radio.
---@class TGFB.Spawn.Aircraft.Unit
local AC_Unit = {}

---CLIENT and PLAYER are not skills but slots: an AI group carrying one sits on
---the ramp forever, so `force` is what builds such a slot by hand.
---@param skill TGFB.Spawn.SkillLike
---@param force? boolean  default false
---@return TGFB.Spawn.Aircraft
function AC_Unit:set_skill(skill, force) end

---Helicopters only.
---@param length TGFB.Spawn.DistanceLike
---@return TGFB.Spawn.Aircraft
function AC_Unit:set_Heli_rope(length) end

---@param livery string  a livery id; "" is the airframe default
---@return TGFB.Spawn.Aircraft
function AC_Unit:Set_livery(livery) end

---Digits only -- the ME writes it as text and reads it as a number. The width
---is kept: "010" and "10" are different tails.
---@param number string
---@return TGFB.Spawn.Aircraft
function AC_Unit:Set_onboard_num(number) end

---`sign` is the callsign family, or the whole table. `.unit` is NOT read: the
---spawn walks it 1..n across the flight, which is what makes a "Uzi 1-3".
---@param sign TGFB.Spawn.Callsign|{ Sign: TGFB.Spawn.Callsign?, Group: integer?, unit: integer?, Unit_type: string? }
---@param flight? integer  the flight number, default 1
---@return TGFB.Spawn.Aircraft
function AC_Unit:Set_callsign(sign, flight) end

---HERTZ, not MHz -- the band the ME's own frequency box takes. Anything outside
---1-400 MHz is refused with a line in the log.
---@param frequency number  Hz
---@param modulation? TGFB.Spawn.ModulationLike  default AM
---@return TGFB.Spawn.Aircraft
function AC_Unit:Set_radio(frequency, modulation) end

---Mission time, not a delay: the second the group comes alive on, which is what
---pairs it with late activation.
---@param when TGFB.Spawn.TimeLike
---@return TGFB.Spawn.Aircraft
function AC_Unit:Set_start_time(when) end

---Start it with the engines running. Read by the first waypoint, and only on an
---airfield: it picks TakeOffParkingHot over TakeOffParking. An air start is hot
---either way.
---@return TGFB.Spawn.Aircraft
function AC_Unit:Spawn_HOT() end

--#endregion

--#region Aircraft.OVERWRITE

---Names, ids, country, and the raw ME table.
---@class TGFB.Spawn.Aircraft.OVERWRITE
local AC_Over = {}

---Use this group name instead of the generated one.
---@param name string
---@return TGFB.Spawn.Aircraft
function AC_Over:Force_name(name) end

---@param units table<integer, string>  unit id -> unit name
---@param group_id integer
---@return TGFB.Spawn.Aircraft
function AC_Over:Set_IDS(units, group_id) end

---Mark it as a dynamic-slot template.
---@param enable? boolean  default true
---@return TGFB.Spawn.Aircraft
function AC_Over:Set_Dyn_template(enable) end

---Draw a fresh group / unit id set, or keep the one this class was read with.
---
---A class read off the mission keeps its ids, so a respawn lands on the same
---identity. Turn this on to make it a copy instead -- which is what `clone`
---does for you.
---@param fresh? boolean  default true
---@return TGFB.Spawn.Aircraft
function AC_Over:Fresh_IDS(fresh) end

---@param country country.id
---@return TGFB.Spawn.Aircraft
function AC_Over:Set_country(country) end

---An ME group table straight in. This LOCKs the class: `:Spawn()` replays the
---table whole instead of rebuilding it out of the builders.
---@param data TGFB.ME.Group.Aircraft
---@return TGFB.Spawn.Aircraft
function AC_Over:Set_DATA(data) end

--#endregion

--#region Aircraft.GET

---@class TGFB.Spawn.Aircraft.GET
local AC_Get = {}

---The ME group table as it last went out.
---@return TGFB.ME.Group.Aircraft
function AC_Get:Get_DATA() end

--#endregion

--#region Ground

---A ground group: vehicles, infantry, or a train.
---
---A train is a vehicle group like any other with three differences the ME
---hides: the consist is a list of TYPE NAMES on the locomotive rather than
---units of its own (so `.Unit` cannot see it -- `.Train` is the only way in),
---every point of its route rides the rails, and a train is the WHOLE group --
---DCS has nowhere to put a truck standing next to it, so a group that ends up
---holding both is swept at `:Spawn()` and says what it dropped.
---@class TGFB.Spawn.Ground : TGFB.Spawn.Master
---@field Task TGFB.Spawn.Ground.Task
---@field Unit TGFB.Spawn.Ground.Unit
---@field Train TGFB.Spawn.Ground.Train
---@field WP TGFB.Spawn.Ground.WP
---@field Props TGFB.Spawn.Ground.Props
---@field OVERWRITE TGFB.Spawn.Ground.OVERWRITE
---@field GET TGFB.Spawn.Ground.GET
---@field General_Settings TGFB.Spawn.Ground.General_Settings
---@field Spawn_Settings TGFB.Spawn.Ground.Spawn_Settings
local Ground = {}

---The group and nothing else -- `.GET:Get_DATA()` is the table that was pushed.
---@return Group|nil group  nil on failure
function Ground:Spawn() end

---@param strict? boolean  default false -- see TGFB.Spawn.Aircraft.COPY
---@return TGFB.Spawn.Ground
function Ground:COPY(strict) end

--#endregion

--#region Ground.Task

---Route actions, commands and options. `WP` is 0-BASED.
---@class TGFB.Spawn.Ground.Task
local GR_Task = {}

---@param task TGFB.Task.any
---@param WP? integer  0-based, default 0
---@return TGFB.Spawn.Ground
function GR_Task:Add_task(task, WP) end

---@param command TGFB.Task.any  a Command action, built or not
---@param WP? integer  0-based, default 0
---@return TGFB.Spawn.Ground
function GR_Task:Set_command(command, WP) end

---@param option AI.Option.id|Task_option_name
---@param value boolean|number|string
---@return TGFB.Spawn.Ground
function GR_Task:Set_Option(option, value) end

---@param tasking TGFB.Spawn.TaskingLike
---@return TGFB.Spawn.Ground
function GR_Task:Set_Preset(tasking) end

---The three a vehicle group really uses, spelled out so you do not have to
---build an Option table for them.
---@param rule TGFB.Spawn.ROE.Ground|AI.Option.Ground.val.ROE
---@return TGFB.Spawn.Ground
function GR_Task:Set_ROE(rule) end

---@param state TGFB.Spawn.Alarm_state|AI.Option.Ground.val.ALARM_STATE
---@return TGFB.Spawn.Ground
function GR_Task:Set_Alarm_state(state) end

---@param enable? boolean  default true
---@return TGFB.Spawn.Ground
function GR_Task:Enable_EPLRS(enable) end

---Drop every action on one waypoint.
---@param WP integer  0-based
---@return TGFB.Spawn.Ground
function GR_Task:Clear(WP) end

---@return TGFB.Spawn.Ground
function GR_Task:Clear_all() end

---@param what TGFB.Task.any|AI.Option.id
---@param value? boolean|number|string
---@return boolean
function GR_Task:Allows(what, value) end

--#endregion

--#region Ground.Unit

---One vehicle, builder side. Everything optional falls back to the GROUP value,
---so a whole group is still one `Add()` and a single unit can still differ.
---
---A LIVE pointer into the class's own unit list: adding or removing a unit
---invalidates it.
---@class TGFB.Spawn.Ground.Unit_info
---@field Type_name string
---@field Relative_pos TGFB.Vec|nil  offset from the group point, BEFORE the group rotation
---@field Heading number|nil         degrees, absolute
---@field Skill TGFB.Spawn.Skill|nil
---@field CA_Able boolean|nil        playerCanDrive
---@field Cold_start boolean|nil
---@field Livery string|nil
---@field Unit_name string|nil       filled when the class was PARSED, empty for a hand-built unit
---@field unitId integer|nil
local GR_Unit_info = {}

---@return table<string, TGFB.Spawn.Value>
function GR_Unit_info:Get_properties() end

---@param id string
---@param value TGFB.Spawn.Value
function GR_Unit_info:Set_property(id, value) end

---@return table<string, TGFB.Spawn.Value>
function GR_Unit_info:Get_ammo() end

---@param id string
---@param value TGFB.Spawn.Value
function GR_Unit_info:Set_ammo(id, value) end

---The consist behind this unit -- type names, nose to tail. Written only on a
---locomotive; `.Train` is the only thing that fills it.
---@return string[]
function GR_Unit_info:Get_wagons() end

---The units. Indexing is 0-BASED and past the end is nil.
---@class TGFB.Spawn.Ground.Unit : { [integer]: TGFB.Spawn.Ground.Unit_info }
local GR_Unit = {}

---Add units. Five spellings, all one call on the C++ side:
---
---    Add("BTR-80")                 one of them
---    Add("BTR-80", 4)              four, laid out by :Arrange
---    Add("BTR-80", offset, 90)     one, placed by hand
---    Add{ "BTR-80", "BMP-2" }      one of each, in order
---    Add{ ["BTR-80"] = 4 }         type -> count
---@param what string|string[]|table<string, integer>|TGFB.Spawn.Ground.Unit_info
---@param b? integer|TGFB.VecLike   a count, or the offset
---@param heading? number           degrees, with an offset
---@return TGFB.Spawn.Ground
function GR_Unit:Add(what, b, heading) end

---An index (0-based), or every unit of that type name.
---@param which integer|string
---@return TGFB.Spawn.Ground
function GR_Unit:Remove(which) end

---@return TGFB.Spawn.Ground
function GR_Unit:Clear() end

---Fill in every unit that carries no offset of its own. A hand-placed one stays
---put. CUSTOM lays out nothing -- use `:Place`.
---@param shape TGFB.Spawn.Layout.Ground
---@param spacing? number  meters
---@return TGFB.Spawn.Ground
function GR_Unit:Arrange(shape, spacing) end

---@param meters number
---@return TGFB.Spawn.Ground
function GR_Unit:Set_spacing(meters) end

---@param idx integer  0-based
---@param offset TGFB.VecLike  from the group point, before the group rotation
---@return TGFB.Spawn.Ground
function GR_Unit:Place(idx, offset) end

---Group wide with one argument, one unit with two. A per-unit value wins.
---@param a TGFB.Spawn.SkillLike|integer
---@param skill? TGFB.Spawn.SkillLike
---@return TGFB.Spawn.Ground
function GR_Unit:Set_skill(a, skill) end

---@param a string|integer
---@param livery? string
---@return TGFB.Spawn.Ground
function GR_Unit:Set_livery(a, livery) end

---@param a number   degrees, or the unit index
---@param degrees? number
---@return TGFB.Spawn.Ground
function GR_Unit:Set_heading(a, degrees) end

---@param able? boolean  default true
---@return TGFB.Spawn.Ground
function GR_Unit:Can_Combined_Arms(able) end

---@param cold? boolean  default true
---@return TGFB.Spawn.Ground
function GR_Unit:Cold_at_start(cold) end

---EPLRS / CA capable vehicles. HERTZ.
---@param frequency number
---@param modulation? TGFB.Spawn.ModulationLike  default AM
---@return TGFB.Spawn.Ground
function GR_Unit:Set_radio(frequency, modulation) end

---@param when TGFB.Spawn.TimeLike
---@return TGFB.Spawn.Ground
function GR_Unit:Set_start_time(when) end

---No argument is the whole group; a type name counts that type.
---@param type_name? string
---@return integer
function GR_Unit:Count(type_name) end

---Every unit, as a 1-based array of live views.
---@return TGFB.Spawn.Ground.Unit_info[]
function GR_Unit:List() end

--#endregion

--#region Ground.Train

---The consist. A rake is a list of TYPE NAMES on ONE unit -- the locomotive --
---and not units of its own, so none of it is reachable through `.Unit`: adding
---a wagon there would put a boxcar on the map by itself.
---
---Every call takes the locomotive's index and defaults to unit 0, which is
---where a train the ME wrote keeps it. `Position` is the place in the rake, 0
---being the wagon coupled straight behind the locomotive; past the end is a
---no-op rather than a resize, because a consist with a hole in it is not
---something DCS can pull.
---
---There is no rails switch: a group whose units are rail types IS a train and
---the route action follows from that.
---@class TGFB.Spawn.Ground.Train
local GR_Train = {}

---Locomotive AND rake in one call. Vehicles already in the group are dropped,
---loudly -- a train is the whole group or it is not a train.
---@param locomotive string
---@param wagons? string|string[]
---@return TGFB.Spawn.Ground
function GR_Train:Add_train(locomotive, wagons) end

---Retypes it and keeps the rake.
---@param a string|integer   the type name, or the locomotive's index
---@param type_name? string
---@return TGFB.Spawn.Ground
function GR_Train:Set_locomotive(a, type_name) end

---    Add_wagon("type")           one
---    Add_wagon("type", 6)        six of them
---    Add_wagon(1, "type", 6)     onto the locomotive at index 1
---    Add_wagon{ "a", "b", "c" }  in that order
---@param a string|string[]|integer
---@param b? string|integer
---@param count? integer
---@return TGFB.Spawn.Ground
function GR_Train:Add_wagon(a, b, count) end

---Replace the whole rake.
---@param a string[]|integer  the rake, or the locomotive's index
---@param wagons? string[]
---@return TGFB.Spawn.Ground
function GR_Train:Set_wagons(a, wagons) end

---Couple one in mid rake -- everything behind it shuffles back a place.
---@param position integer  0-based
---@param type_name string
---@return TGFB.Spawn.Ground
function GR_Train:Insert_wagon(position, type_name) end

---A position in the rake, or every wagon of that type.
---@param which integer|string
---@return TGFB.Spawn.Ground
function GR_Train:Remove_wagon(which) end

---@param loco_idx? integer  default: every locomotive
---@return TGFB.Spawn.Ground
function GR_Train:Clear(loco_idx) end

---@param from integer
---@param to integer
---@return TGFB.Spawn.Ground
function GR_Train:Move_wagon(from, to) end

---The rake turned end for end.
---@return TGFB.Spawn.Ground
function GR_Train:Reverse() end

--#endregion

--#region Ground.WP

---One waypoint of a ground route. Off Road / On Road are formations in the ME's
---eyes, which is why the road switch and the shape the group drives in are the
---same field.
---
---A LIVE pointer -- see `TGFB.Spawn.Ground.Unit_info`.
---@class TGFB.Spawn.Ground.WP_info
---@field Location TGFB.Vec
---@field Formation TGFB.Spawn.VehicleFormation
---@field speed TGFB.Speed_Conversions|nil  nil = the group speed
---@field Name string|nil
---@field ETA number|nil  seconds
---@field Formation_template string|nil  a custom shape saved in the mission; setting it IS what makes the point custom, and Formation is ignored while it is set
local GR_WP_info = {}

---@return table|nil
function GR_WP_info:Get_task() end

---@param task TGFB.Task.any
function GR_WP_info:Add_task(task) end

---The route. 0-BASED, past the end is nil.
---@class TGFB.Spawn.Ground.WP : { [integer]: TGFB.Spawn.Ground.WP_info }
local GR_WP = {}

---Append a waypoint, or a whole route.
---@param where TGFB.VecLike|TGFB.SplineLike
---@param formation? TGFB.Spawn.FormationLike
---@param speed? TGFB.Spawn.SpeedLike
---@return TGFB.Spawn.Ground
function GR_WP:Add(where, formation, speed) end

---@param idx integer  0-based
---@return TGFB.Spawn.Ground
function GR_WP:Remove(idx) end

---@return TGFB.Spawn.Ground
function GR_WP:Clear() end

---One argument writes the WHOLE route and the group default; two write one leg.
---@param a TGFB.Spawn.SpeedLike|integer
---@param speed? TGFB.Spawn.SpeedLike
---@return TGFB.Spawn.Ground
function GR_WP:Set_speed(a, speed) end

---@param a TGFB.Spawn.FormationLike|integer
---@param formation? TGFB.Spawn.FormationLike
---@return TGFB.Spawn.Ground
function GR_WP:Set_formation(a, formation) end

---On Road / Off Road across the whole route.
---@param on_road? boolean  default true
---@return TGFB.Spawn.Ground
function GR_WP:Use_roads(on_road) end

---@param idx integer  0-based
---@param name string
---@return TGFB.Spawn.Ground
function GR_WP:Set_name(idx, name) end

---@param idx integer  0-based
---@param seconds TGFB.Spawn.TimeLike
---@return TGFB.Spawn.Ground
function GR_WP:Set_ETA(idx, seconds) end

---@return integer
function GR_WP:Count() end

---@return TGFB.Spawn.Ground.WP_info[]
function GR_WP:List() end

--#endregion

--#region Ground.Props

---AddPropVehicle and the magazine. No `Available()` the way Aircraft has one:
---the payload DB only carries Aircraft and Helicopter, so nothing can be listed
---for a vehicle.
---@class TGFB.Spawn.Ground.Props
local GR_Props = {}

---Group wide with two arguments, one unit with three.
---@param a string|integer  the property id, or the unit index
---@param b string|TGFB.Spawn.Value
---@param value? TGFB.Spawn.Value
---@return TGFB.Spawn.Ground
function GR_Props:Set(a, b, value) end

---@param a string|integer
---@param b string|TGFB.Spawn.Value
---@param value? TGFB.Spawn.Value
---@return TGFB.Spawn.Ground
function GR_Props:Set_ammo(a, b, value) end

---@return TGFB.Spawn.Ground
function GR_Props:Reset() end

---@param id string
---@return boolean
function GR_Props:Has(id) end

---@return table<string, TGFB.Spawn.Value>
function GR_Props:Get() end

---@return table<string, TGFB.Spawn.Value>
function GR_Props:Get_ammo() end

--#endregion

--#region Ground.OVERWRITE

---@class TGFB.Spawn.Ground.OVERWRITE
local GR_Over = {}

---@param name string
---@return TGFB.Spawn.Ground
function GR_Over:Force_name(name) end

---@param units table<integer, string>  unit id -> unit name
---@param group_id integer
---@return TGFB.Spawn.Ground
function GR_Over:Set_IDS(units, group_id) end

---@param fresh? boolean  default true -- see TGFB.Spawn.Aircraft.OVERWRITE.Fresh_IDS
---@return TGFB.Spawn.Ground
function GR_Over:Fresh_IDS(fresh) end

---@param country country.id
---@return TGFB.Spawn.Ground
function GR_Over:Set_country(country) end

---VISIBLE before activation.
---@param visible? boolean  default true
---@return TGFB.Spawn.Ground
function GR_Over:Set_visible(visible) end

---@param manual? boolean  default true
---@return TGFB.Spawn.Ground
function GR_Over:Set_manual_heading(manual) end

---An ME group table straight in. LOCKs the class -- see the Aircraft one.
---@param data TGFB.ME.Group.Vehicle
---@return TGFB.Spawn.Ground
function GR_Over:Set_DATA(data) end

---The group's spawn condition: a line of Lua that must `return true`, and the
---chance of running it at all.
---@param lua string
---@param probability? number  0-1, default 1
---@return TGFB.Spawn.Ground
function GR_Over:Set_condition(lua, probability) end

--#endregion

--#region Ground.GET

---@class TGFB.Spawn.Ground.GET
local GR_Get = {}

---@return TGFB.ME.Group.Vehicle
function GR_Get:Get_DATA() end

---@return TGFB.Spawn.Ground.Unit_info[]
function GR_Get:Units() end

---@return TGFB.Spawn.Ground.WP_info[]
function GR_Get:Route() end

---@return integer
function GR_Get:Unit_count() end

---Absolute, rotation applied -- where the units will actually land.
---@return TGFB.Vec[]
function GR_Get:Unit_positions() end

---@return TGFB.Vec
function GR_Get:Center() end

---@return TGFB.Spline
function GR_Get:Route_spline() end

---@return number  meters
function GR_Get:Route_length() end

---True as soon as ANY unit is a rail type, not only when the group is a well
---formed train.
---@return boolean
function GR_Get:Is_train() end

---@param loco_idx? integer  default 0
---@return integer
function GR_Get:Wagon_count(loco_idx) end

---@param loco_idx? integer  default 0
---@return string[]
function GR_Get:Wagons(loco_idx) end

--#endregion

--#region Ship

---A naval group.
---@class TGFB.Spawn.Ship : TGFB.Spawn.Master
---@field Task TGFB.Spawn.Ship.Task
---@field Unit TGFB.Spawn.Ship.Unit
---@field WP TGFB.Spawn.Ship.WP
---@field Carrier TGFB.Spawn.Ship.Carrier
---@field OVERWRITE TGFB.Spawn.Ship.OVERWRITE
---@field GET TGFB.Spawn.Ship.GET
---@field General_Settings TGFB.Spawn.Ship.General_Settings
---@field Spawn_Settings TGFB.Spawn.Ship.Spawn_Settings
local Ship = {}

---The group and nothing else -- `.GET:Get_DATA()` is the table that was pushed.
---@return Group|nil group  nil on failure
function Ship:Spawn() end

---@param strict? boolean  default false
---@return TGFB.Spawn.Ship
function Ship:COPY(strict) end

--#endregion

--#region Ship.Task

---A naval group's option set is one entry wide -- ROE -- so there is no alarm
---state here the way Ground has one. `WP` is 0-BASED.
---@class TGFB.Spawn.Ship.Task
local SH_Task = {}

---@param task TGFB.Task.any
---@param WP? integer  0-based, default 0
---@return TGFB.Spawn.Ship
function SH_Task:Add_task(task, WP) end

---@param command TGFB.Task.any  a Command action, built or not
---@param WP? integer  0-based, default 0
---@return TGFB.Spawn.Ship
function SH_Task:Set_command(command, WP) end

---@param option AI.Option.id|Task_option_name
---@param value boolean|number|string
---@return TGFB.Spawn.Ship
function SH_Task:Set_Option(option, value) end

---@param tasking TGFB.Spawn.TaskingLike
---@return TGFB.Spawn.Ship
function SH_Task:Set_Preset(tasking) end

---@param rule TGFB.Spawn.ROE.Naval|AI.Option.Naval.val.ROE
---@return TGFB.Spawn.Ship
function SH_Task:Set_ROE(rule) end

---@param enable? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Task:Enable_EPLRS(enable) end

---@param WP integer  0-based
---@return TGFB.Spawn.Ship
function SH_Task:Clear(WP) end

---@return TGFB.Spawn.Ship
function SH_Task:Clear_all() end

---@param what TGFB.Task.any|AI.Option.id
---@param value? boolean|number|string
---@return boolean
function SH_Task:Allows(what, value) end

--#endregion

--#region Ship.Unit

---One hull, builder side. A LIVE pointer -- see the Ground one.
---@class TGFB.Spawn.Ship.Unit_info
---@field Type_name string
---@field Relative_pos TGFB.Vec|nil  offset from the group point, BEFORE the group rotation
---@field Heading number|nil         degrees, absolute
---@field Skill TGFB.Spawn.Skill|nil
---@field Livery string|nil
---@field Frequency number|nil       Hz
---@field Modulation radio.modulation|nil
---@field Unit_name string|nil
---@field unitId integer|nil
local SH_Unit_info = {}

---What the hull is loaded with -- filtered down to what differs from the
---type's default fit, like the table key it becomes.
---@return table<string, TGFB.Spawn.Value>
function SH_Unit_info:Get_ammo() end

---@param id string
---@param value TGFB.Spawn.Value
function SH_Unit_info:Set_ammo(id, value) end

---This hull's own carrier block, or nil -- unset falls back to the group's,
---which is what `.Carrier` writes when it is handed no index.
---@return TGFB.Spawn.Carrier_options|nil
function SH_Unit_info:Get_carrier() end

---The hulls. 0-BASED, past the end is nil.
---@class TGFB.Spawn.Ship.Unit : { [integer]: TGFB.Spawn.Ship.Unit_info }
local SH_Unit = {}

---The same five spellings Ground's `Add` takes.
---@param what string|string[]|table<string, integer>|TGFB.Spawn.Ship.Unit_info
---@param b? integer|TGFB.VecLike
---@param heading? number
---@return TGFB.Spawn.Ship
function SH_Unit:Add(what, b, heading) end

---@param which integer|string
---@return TGFB.Spawn.Ship
function SH_Unit:Remove(which) end

---@return TGFB.Spawn.Ship
function SH_Unit:Clear() end

---SCREEN is the naval one: unit 0 stays put and everything else rings it, which
---is how a carrier group is composed.
---@param shape TGFB.Spawn.Layout.Ship
---@param spacing? number  meters; hulls start at 500, not Ground's 25
---@return TGFB.Spawn.Ship
function SH_Unit:Arrange(shape, spacing) end

---@param meters number
---@return TGFB.Spawn.Ship
function SH_Unit:Set_spacing(meters) end

---@param idx integer  0-based
---@param offset TGFB.VecLike
---@return TGFB.Spawn.Ship
function SH_Unit:Place(idx, offset) end

---@param a TGFB.Spawn.SkillLike|integer
---@param skill? TGFB.Spawn.SkillLike
---@return TGFB.Spawn.Ship
function SH_Unit:Set_skill(a, skill) end

---@param a string|integer
---@param livery? string
---@return TGFB.Spawn.Ship
function SH_Unit:Set_livery(a, livery) end

---@param a number
---@param degrees? number
---@return TGFB.Spawn.Ship
function SH_Unit:Set_heading(a, degrees) end

---Group wide with two arguments, one hull with three -- both are numbers either
---way, so it is the THIRD that tells them apart.
---@param a number   the frequency in Hz, or the hull index
---@param b number|TGFB.Spawn.ModulationLike
---@param modulation? TGFB.Spawn.ModulationLike
---@return TGFB.Spawn.Ship
function SH_Unit:Set_radio(a, b, modulation) end

---@param when TGFB.Spawn.TimeLike
---@return TGFB.Spawn.Ship
function SH_Unit:Set_start_time(when) end

---@param type_name? string
---@return integer
function SH_Unit:Count(type_name) end

---@return TGFB.Spawn.Ship.Unit_info[]
function SH_Unit:List() end

--#endregion

--#region Ship.WP

---One waypoint of a naval route. No formation and no road: what a vehicle point
---spends on those, a ship point spends on the depth.
---@class TGFB.Spawn.Ship.WP_info
---@field Location TGFB.Vec
---@field speed TGFB.Speed_Conversions|nil
---@field Depth TGFB.Distance_Conversions|nil  BELOW the surface, so a positive number dives; nil is the surface
---@field Name string|nil
---@field ETA number|nil  seconds
local SH_WP_info = {}

---@return table|nil
function SH_WP_info:Get_task() end

---@param task TGFB.Task.any
function SH_WP_info:Add_task(task) end

---The track. 0-BASED, past the end is nil.
---@class TGFB.Spawn.Ship.WP : { [integer]: TGFB.Spawn.Ship.WP_info }
local SH_WP = {}

---@param where TGFB.VecLike|TGFB.SplineLike
---@param speed? TGFB.Spawn.SpeedLike
---@param depth? TGFB.Spawn.DistanceLike
---@return TGFB.Spawn.Ship
function SH_WP:Add(where, speed, depth) end

---@param idx integer  0-based
---@return TGFB.Spawn.Ship
function SH_WP:Remove(idx) end

---@return TGFB.Spawn.Ship
function SH_WP:Clear() end

---One argument writes the whole track and the group default.
---@param a TGFB.Spawn.SpeedLike|integer
---@param speed? TGFB.Spawn.SpeedLike
---@return TGFB.Spawn.Ship
function SH_WP:Set_speed(a, speed) end

---@param a TGFB.Spawn.DistanceLike|integer
---@param depth? TGFB.Spawn.DistanceLike
---@return TGFB.Spawn.Ship
function SH_WP:Set_depth(a, depth) end

---Every depth cleared, the group's included.
---@return TGFB.Spawn.Ship
function SH_WP:Surface() end

---@param idx integer  0-based
---@param name string
---@return TGFB.Spawn.Ship
function SH_WP:Set_name(idx, name) end

---@param idx integer  0-based
---@param seconds TGFB.Spawn.TimeLike
---@return TGFB.Spawn.Ship
function SH_WP:Set_ETA(idx, seconds) end

---@return integer
function SH_WP:Count() end

---@return TGFB.Spawn.Ship.WP_info[]
function SH_WP:List() end

--#endregion

--#region Ship.Carrier

---The deck, in two halves.
---
---The SWITCHES are keys the ME writes onto the unit table. They take an
---optional hull index and write the group's block without one -- a group holds
---at most one carrier often enough that the index is noise.
---
---The BEACONS are not keys at all: DCS turns one on by running a COMMAND at the
---carrier, and every one of those wants a live Unit that does not exist until
---the group is on the map. So what is set here is held and pushed at the END of
---`:Spawn()`, which is also why none of it reads back off `.GET`.
---
---Nothing refuses a call on a hull that is not a carrier: the settings simply
---never reach the table.
---@class TGFB.Spawn.Ship.Carrier
local SH_Carrier = {}

---Keys left out of the table keep whatever they had.
---@param a TGFB.Spawn.Carrier_options|integer  the block, or the hull index
---@param options? TGFB.Spawn.Carrier_options
---@return TGFB.Spawn.Ship
function SH_Carrier:Set_options(a, options) end

---@param allow? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Carrier:Hot_start(allow) end

---@param unlimited? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Carrier:Unlimited_munitions(unlimited) end

---@param unlimited? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Carrier:Unlimited_aircraft(unlimited) end

---@param unlimited? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Carrier:Unlimited_fuel(unlimited) end

---@param enable? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Carrier:Dynamic_spawn(enable) end

---@param enable? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Carrier:Dynamic_cargo(enable) end

---Open the air wing, or clear it. Enabling one writes an EMPTY wing -- named
---after the hull, one squadron, no groups in it -- which is what the ME's own
---panel puts on a deck the moment it is selected.
---
---A Kuznetsov is a carrier and never a Supercarrier; the call is ignored on a
---hull the module does not handle.
---@param enable? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Carrier:Supercarrier(enable) end

---The PLAIN word -- it is hashed when the table is written. No word leaves the
---station open to anyone.
---@param allow? boolean  default true
---@param password? string
---@return TGFB.Spawn.Ship
function SH_Carrier:Allow_Airboss(allow, password) end

---@param allow? boolean  default true
---@param password? string
---@return TGFB.Spawn.Ship
function SH_Carrier:Allow_LSO(allow, password) end

---The whole recovery fit in one call. Called bare it is a deck a player can
---land on: TACAN 74X "CVN", ICLS 1, Link 4 and ACLS.
---@param tacan? integer  default 74
---@param icls? integer   default 1, 1-20
---@param acls? boolean   default true
---@param link4? boolean  default true
---@param band? TGFB.Spawn.Beacon_mode  default X
---@param callsign? string  default "CVN"
---@return TGFB.Spawn.Ship
function SH_Carrier:Setup(tacan, icls, acls, link4, band, callsign) end

---@param channel integer
---@param band? TGFB.Spawn.Beacon_mode  default X
---@param callsign? string  default "CVN"
---@return TGFB.Spawn.Ship
function SH_Carrier:Set_TACAN(channel, band, callsign) end

---@param channel integer  1-20
---@return TGFB.Spawn.Ship
function SH_Carrier:Set_ICLS(channel) end

---@param frequency? number  Hz, default 336 MHz; the ME hands out 331-399 MHz
---@return TGFB.Spawn.Ship
function SH_Carrier:Set_Link4(frequency) end

---@param enable? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Carrier:Set_ACLS(enable) end

---@return TGFB.Spawn.Ship
function SH_Carrier:Clear_beacons() end

---Which hull radiates, for a task force with two decks. Unset is the first
---carrier in the group.
---@param idx integer  0-based
---@return TGFB.Spawn.Ship
function SH_Carrier:Set_deck(idx) end

--#endregion

--#region Ship.OVERWRITE

---@class TGFB.Spawn.Ship.OVERWRITE
local SH_Over = {}

---@param name string
---@return TGFB.Spawn.Ship
function SH_Over:Force_name(name) end

---@param units table<integer, string>
---@param group_id integer
---@return TGFB.Spawn.Ship
function SH_Over:Set_IDS(units, group_id) end

---@param fresh? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Over:Fresh_IDS(fresh) end

---@param country country.id
---@return TGFB.Spawn.Ship
function SH_Over:Set_country(country) end

---@param visible? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Over:Set_visible(visible) end

---@param manual? boolean  default true
---@return TGFB.Spawn.Ship
function SH_Over:Set_manual_heading(manual) end

---@param data TGFB.ME.Group.Ship
---@return TGFB.Spawn.Ship
function SH_Over:Set_DATA(data) end

---@param lua string
---@param probability? number  0-1, default 1
---@return TGFB.Spawn.Ship
function SH_Over:Set_condition(lua, probability) end

--#endregion

--#region Ship.GET

---@class TGFB.Spawn.Ship.GET
local SH_Get = {}

---@return TGFB.ME.Group.Ship
function SH_Get:Get_DATA() end

---@return TGFB.Spawn.Ship.Unit_info[]
function SH_Get:Units() end

---@return TGFB.Spawn.Ship.WP_info[]
function SH_Get:Route() end

---@return integer
function SH_Get:Unit_count() end

---@return TGFB.Vec[]
function SH_Get:Unit_positions() end

---@return TGFB.Vec
function SH_Get:Center() end

---@return TGFB.Spline
function SH_Get:Route_spline() end

---@return number  meters
function SH_Get:Route_length() end

---@param idx? integer  0-based, default 0
---@return boolean
function SH_Get:Is_carrier(idx) end

---Every hull of the group that is one, by index.
---@return integer[]
function SH_Get:Carriers() end

---The group's deck block -- what a carrier unit that carries none of its own is
---written with.
---@return TGFB.Spawn.Carrier_options
function SH_Get:Carrier_options() end

--#endregion

--#region Static

---A static object: structure, FARP, cargo, or a smoke / fire effect.
---
---No `.Task` and no `.WP`: a static has no controller -- addStaticObject hands
---back a StaticObject, not a Group -- and it never moves, so the whole route
---half of the other classes is missing rather than empty. Every control is
---write-only; `.GET` is the one that answers.
---@class TGFB.Spawn.Static : TGFB.Spawn.Master
---@field Unit TGFB.Spawn.Static.Unit
---@field Cargo TGFB.Spawn.Static.Cargo
---@field FARP TGFB.Spawn.Static.FARP
---@field Effect TGFB.Spawn.Static.Effect
---@field OVERWRITE TGFB.Spawn.Static.OVERWRITE
---@field GET TGFB.Spawn.Static.GET
---@field General_Settings TGFB.Spawn.Static.General_Settings
---@field Spawn_Settings TGFB.Spawn.Static.Spawn_Settings
local Static = {}

---The static and nothing else -- `.GET:Get_DATA()` is the table that was pushed.
---@return StaticObject|nil static  nil on failure
function Static:Spawn() end

---@param strict? boolean  default false
---@return TGFB.Spawn.Static
function Static:COPY(strict) end

---The object itself.
---@class TGFB.Spawn.Static.Unit
local ST_Unit = {}

---@param type_name string
---@return TGFB.Spawn.Static
function ST_Unit:Set_type(type_name) end

---@param degrees number
---@return TGFB.Spawn.Static
function ST_Unit:Set_heading(degrees) end

---@param livery string
---@return TGFB.Spawn.Static
function ST_Unit:Set_livery(livery) end

---Spawn it as a wreck.
---@param dead? boolean  default true
---@return TGFB.Spawn.Static
function ST_Unit:Set_dead(dead) end

---Ride on a unit: the static is placed at `offset` from it and moves with it.
---
---A UNIT, never a Group -- linkUnit is a unit id and a group id is a counter of
---its own. The offset is 2D in the CARRIER's frame; leaving the heading out
---means "face the way it already faces".
---@param a integer|Unit|TGFB.Spawn.Link
---@param offset? TGFB.VecLike
---@param heading? number  degrees relative to the carrier
---@return TGFB.Spawn.Static
function ST_Unit:Set_link(a, offset, heading) end

---@return TGFB.Spawn.Static
function ST_Unit:Clear_link() end

---mass / canCargo / lenghtRope. Setting a mass is what makes the static
---liftable, and the type has to be one the cargo DB knows -- `.GET:Is_Cargo()`
---is that test, and the build runs it again, so a mass set on a bunker is
---dropped rather than sent to DCS.
---@class TGFB.Spawn.Static.Cargo
local ST_Cargo = {}

---@param mass TGFB.Spawn.MassLike
---@return TGFB.Spawn.Static
function ST_Cargo:Set_mass(mass) end

---@param length TGFB.Spawn.DistanceLike
---@return TGFB.Spawn.Static
function ST_Cargo:Set_rope(length) end

---@return TGFB.Spawn.Static
function ST_Cargo:Clear() end

---The heliport radio and the six service switches. Every one is ignored unless
---the type is a FARP -- `.GET:Is_FARP()` answers that ahead of time, and
---nothing here refuses the call: the settings simply never reach the table.
---@class TGFB.Spawn.Static.FARP
local ST_FARP = {}

---@param callsign_id integer
---@return TGFB.Spawn.Static
function ST_FARP:Set_callsign(callsign_id) end

---@param frequency number  Hz
---@param modulation? TGFB.Spawn.ModulationLike  default AM
---@return TGFB.Spawn.Static
function ST_FARP:Set_radio(frequency, modulation) end

---@param allow? boolean  default true
---@return TGFB.Spawn.Static
function ST_FARP:Hot_start(allow) end

---@param unlimited? boolean  default true
---@return TGFB.Spawn.Static
function ST_FARP:Unlimited_munitions(unlimited) end

---@param unlimited? boolean  default true
---@return TGFB.Spawn.Static
function ST_FARP:Unlimited_aircraft(unlimited) end

---@param unlimited? boolean  default true
---@return TGFB.Spawn.Static
function ST_FARP:Unlimited_fuel(unlimited) end

---@param enable? boolean  default true
---@return TGFB.Spawn.Static
function ST_FARP:Dynamic_spawn(enable) end

---@param enable? boolean  default true
---@return TGFB.Spawn.Static
function ST_FARP:Dynamic_cargo(enable) end

---Keys left out keep whatever they had.
---@param options TGFB.Spawn.Services
---@return TGFB.Spawn.Static
function ST_FARP:Set_options(options) end

---The smoke and fire block. Preset and transparency go out on every non-FARP
---static whether or not anyone touched them -- the ME writes both
---unconditionally -- while course, line length and radius stay unset until they
---are asked for, because a preset that is not a line or a disc has no use for
---them.
---@class TGFB.Spawn.Static.Effect
local ST_Effect = {}

---@param preset TGFB.Spawn.EffectLike
---@return TGFB.Spawn.Static
function ST_Effect:Set_preset(preset) end

---@param fraction number  0-1
---@return TGFB.Spawn.Static
function ST_Effect:Set_transparency(fraction) end

---@param degrees number
---@return TGFB.Spawn.Static
function ST_Effect:Set_course(degrees) end

---@param length TGFB.Spawn.DistanceLike
---@return TGFB.Spawn.Static
function ST_Effect:Set_line_length(length) end

---@param radius TGFB.Spawn.DistanceLike
---@return TGFB.Spawn.Static
function ST_Effect:Set_radius(radius) end

---@return TGFB.Spawn.Static
function ST_Effect:Clear() end

---Set_IDS takes the two ids straight rather than Ground's map: there is one
---object, so there is nothing to key on.
---@class TGFB.Spawn.Static.OVERWRITE
local ST_Over = {}

---@param name string
---@return TGFB.Spawn.Static
function ST_Over:Force_name(name) end

---@param unit_id integer
---@param group_id integer
---@return TGFB.Spawn.Static
function ST_Over:Set_IDS(unit_id, group_id) end

---@param fresh? boolean  default true
---@return TGFB.Spawn.Static
function ST_Over:Fresh_IDS(fresh) end

---@param country country.id
---@return TGFB.Spawn.Static
function ST_Over:Set_country(country) end

---shape_name follows type_name and category comes out of the DB. Both of these
---are for the types the DB does not answer for -- a mod static, or one whose
---model is not named after it.
---@param shape_name string
---@return TGFB.Spawn.Static
function ST_Over:Set_shape(shape_name) end

---@param category string  the ME bucket: 'Fortifications', 'Heliports', ...
---@return TGFB.Spawn.Static
function ST_Over:Set_category(category) end

---@param data TGFB.ME.Static
---@return TGFB.Spawn.Static
function ST_Over:Set_DATA(data) end

---The only way to read a Static. Everything answers off what the class WILL
---spawn, except `Get_DATA` -- the table as it last went out -- and `Live`,
---which is the object DCS is holding.
---@class TGFB.Spawn.Static.GET
local ST_Get = {}

---@return TGFB.ME.Static
function ST_Get:Get_DATA() end

---@return string
function ST_Get:Type() end

---The DB bucket, or the forced one.
---@return string
function ST_Get:Category() end

---@return number  degrees
function ST_Get:Heading() end

---@return boolean
function ST_Get:Is_dead() end

---@return TGFB.Spawn.Link|nil
function ST_Get:Link() end

---Where it actually ends up: the link offset resolved against the carrier's
---current position when there is one, the plain location when there is not.
---@return TGFB.Vec
function ST_Get:Position() end

---@return boolean
function ST_Get:Is_FARP() end

---@return boolean
function ST_Get:Is_Cargo() end

---@return TGFB.Spawn.Services
function ST_Get:FARP_options() end

---@return TGFB.Spawn.Effect
function ST_Get:Effect_preset() end

---What DCS will let a helicopter lift -- nil when the type cannot be slung
---whatever mass was set on it.
---@return TGFB.Mass_Conversions|nil
function ST_Get:Cargo_mass() end

---@return StaticObject|nil
function ST_Get:Live() end

--#endregion

--#region enums

-- Utils.Spawn.enum -- every enum the calls above take, at its NATIVE value.
--
-- These NUMBERS are the C++ ones. The OG's action table was 1-based and this
-- one is not, so always name them and never write the integer.
--
-- Every one of them is an `@enum` on a REAL table assigned onto `enum` below --
-- never a `@field` line over a bare local. LuaLS reads an `@enum` NAME as its
-- VALUE type, so a field typed with one is a number and `enum.Skill.HIGH`
-- completes nothing; the assignment is what puts the keys somewhere an editor
-- can see them. Same shape the DCS Scripting Library uses for `land.SurfaceType`,
-- and the same one API/utils.lua uses.
--
-- WHERE DCS ALREADY HAS THE ENUM, ITS NAME IS THE ONE TO REACH FOR. Several of
-- these mirror a table the mission scripting environment publishes --
-- `land.SurfaceType`, `Unit.Category`, `AI.Option.*.val.ROE`, `liquidType`,
-- `Enum_BigSmokePreset` -- key for key and value for value. Anything taking one
-- takes the `*Like` union at the top of this file, so either spelling passes.
--
-- The mirror exists because the DLL really carries one: it reads the same in
-- the GUI and hooks states, where the DCS tables are not there at all. Where
-- DCS spells its own enum with STRINGS and the DLL uses numbers (`AI.Skill`,
-- `AI.Task.VehicleFormation`, `Waypoint_type`, `Waypoint_action`) the two are
-- NOT interchangeable, and only the `*Like` union takes both.

---`Utils.Spawn.enum`.
---@class TGFB.Spawn.enum
---@field Task_type table<string, Task_type>  identifier form -> the spelling the mission file carries ('Antiship_Strike' -> 'Antiship Strike')
---@field Option table<Task_option_name, AI.Option.id>  the ME's own option names -> their ids
local enum = {}

---What `Utils.Spawn.Add` is doing. `new` is the OG spelling of `add` and the
---same value.
---@enum TGFB.Spawn.action
enum.action = {
    add      = 0, -- put a new group in the mission
    clone    = 1, -- copy an existing one, fresh ids
    respawn  = 2, -- rebuild it under its own ids -- addGroup REPLACES it
    teleport = 3, -- the same, somewhere else
    new      = 0, -- OG alias of `add`
}

---What `.Change_location` does to the route it finds. OG mist carried the same
---three as loose flags on teleportToPoint.
---@enum TGFB.Spawn.Route_offset
enum.Route_offset = {
    None    = 0, -- leave the route where it is
    Start   = 1, -- move waypoint 0 only (the default)
    Whole   = 2, -- move the whole route with the group
    Restart = 3, -- move it and re-issue the tasks
}

---What a type-name lookup landed on.
---@enum TGFB.Spawn.Type_rtn
enum.Type_rtn = {
    Success = 0,
    Fail    = 1,
    Carrier = 2,
    FARP    = 3,
}

---A static's `effectPreset`. Same values as DCS's `Enum_BigSmokePreset`, and
---anything taking one takes `TGFB.Spawn.EffectLike` so either spelling passes.
---@enum TGFB.Spawn.Effect
enum.Effect = {
    SMALL_SMOKE_AND_FIRE  = 1,
    MEDIUM_SMOKE_AND_FIRE = 2,
    LARGE_SMOKE_AND_FIRE  = 3,
    HUGE_SMOKE_AND_FIRE   = 4,
    SMALL_SMOKE           = 5,
    MEDIUM_SMOKE          = 6,
    LARGE_SMOKE           = 7,
    HUGE_SMOKE            = 8,
}

---The OG name for the table above, and the same table.
enum.Smoke_Effects = enum.Effect

---@enum TGFB.Spawn.Callsign
enum.Callsign = {
    Hog     = 0,
    Uzi     = 1,
    Enfield = 2,
}

---CLIENT and PLAYER are slots, not skills -- see `.Unit:set_skill`.
---
---NUMERIC, where DCS's own `AI.Skill` is strings ('Average'). The DLL reads
---either, so anything taking one takes `TGFB.Spawn.SkillLike`.
---@enum TGFB.Spawn.Skill
enum.Skill = {
    AVERAGE   = 0,
    CADET     = 1,
    CLIENT    = 2,
    EXCELLENT = 3,
    GOOD      = 4,
    HIGH      = 5,
    PLAYER    = 6,
    RANDOM    = 7,
}

---A ground waypoint's formation. Off Road / On Road are formations in the ME's
---eyes, which is why the road switch lives in here.
---
---NUMERIC, where DCS's own `AI.Task.VehicleFormation` is strings ('Off Road').
---The DLL reads either, so anything taking one takes
---`TGFB.Spawn.FormationLike`.
---@enum TGFB.Spawn.VehicleFormation
enum.VehicleFormation = {
    CONE          = 0,
    DIAMOND       = 1,
    ECHELON_LEFT  = 2,
    ECHELON_RIGHT = 3,
    OFF_ROAD      = 4,
    ON_ROAD       = 5,
    RANK          = 6,
    VEE           = 7,
}

---`Unit.Category` mirrored, so a script running outside a mission state still
---has it. What `Lookups.Category_of` answers with; anything taking one takes
---`TGFB.Spawn.CategoryLike`.
---@enum TGFB.Spawn.Category
enum.Category = {
    AIRPLANE    = 0,
    HELICOPTER  = 1,
    GROUND_UNIT = 2,
    SHIP        = 3,
    STRUCTURE   = 4,
}

---`Group.Category` mirrored -- it has a TRAIN the unit one does not.
---@enum TGFB.Spawn.Group_category
enum.Group_category = {
    AIRPLANE   = 0,
    HELICOPTER = 1,
    GROUND     = 2,
    SHIP       = 3,
    TRAIN      = 4,
}

---`.Unit:Arrange`'s two layout sets, by group kind. A plain namespace table --
---the enums are the two below it.
enum.Layout = {}

---Where `.Unit:Arrange` puts the units it was handed a count for. CUSTOM lays
---out nothing -- positions come from `:Place`.
---@enum TGFB.Spawn.Layout.Ground
enum.Layout.Ground = {
    CUSTOM        = 0,
    LINE          = 1, -- abreast, perpendicular to the group heading
    COLUMN        = 2, -- nose to tail, along it
    WEDGE         = 3,
    VEE           = 4,
    ECHELON_LEFT  = 5,
    ECHELON_RIGHT = 6,
    CIRCLE        = 7,
    SCATTER       = 8, -- random inside spacing * unit count
}

---Stations, not the ME's VehicleFormation: none of this reaches the table, it
---only decides where each hull is dropped.
---@enum TGFB.Spawn.Layout.Ship
enum.Layout.Ship = {
    CUSTOM        = 0,
    COLUMN        = 1, -- line astern
    LINE_ABREAST  = 2,
    WEDGE         = 3,
    ECHELON_LEFT  = 4,
    ECHELON_RIGHT = 5,
    SCREEN        = 6, -- a ring around unit 0
    SCATTER       = 7,
}

---`land.SurfaceType` mirrored, so a script running outside a mission state still
---has it. Same values, and anything taking one takes `TGFB.Spawn.SurfaceLike`.
---@enum TGFB.Spawn.SurfaceType
enum.SurfaceType = {
    LAND          = 1,
    SHALLOW_WATER = 2,
    WATER         = 3,
    ROAD          = 4,
    RUNWAY        = 5,
}

---A route point's altitude reference. NUMERIC, where DCS's own
---`AI.Task.AltitudeType` is strings ('BARO').
---@enum TGFB.Spawn.AltitudeType
enum.AltitudeType = { BARO = 0, RADIO = 1 }

---`radio.modulation` mirrored, same values. `TGFB.Spawn.ModulationLike` is what
---takes either it, the DCS table or the bare word.
---@enum TGFB.Spawn.Modulation
enum.Modulation = { AM = 0, FM = 1 }

---The TACAN band.
---@enum TGFB.Spawn.Beacon_mode
enum.Beacon_mode = { X = 0, Y = 1 }

---Counter-measures are ONE magazine split between the two.
---@enum TGFB.Spawn.Counter
enum.Counter = { CHAFF = 0, FLARE = 1 }

---NUMERIC, where DCS's own `Waypoint_type` alias is strings ('Turning Point').
---@enum TGFB.Spawn.Waypoint_type
enum.Waypoint_type = {
    TURNING_POINT       = 0,
    FIN_POINT           = 1,
    TAKEOFF             = 2,
    TAKEOFF_PARKING     = 3,
    TAKEOFF_PARKING_HOT = 4,
    TAKEOFF_GROUND      = 5,
    TAKEOFF_GROUND_HOT  = 6,
    LAND                = 7,
    LANDING_REFUAR      = 8,
    ON_RAILROADS        = 9,
}

---A waypoint's action. The formation members repeat VehicleFormation, which is
---exactly how the ME stores a ground route. NUMERIC, where DCS's own
---`Waypoint_action` alias is strings.
---@enum TGFB.Spawn.Waypoint_action
enum.Waypoint_action = {
    TURNING_POINT         = 0,
    FLY_OVER_POINT        = 1,
    FIN_POINT             = 2,
    FROM_RUNWAY           = 3,
    FROM_PARKING_AREA     = 4,
    FROM_PARKING_AREA_HOT = 5,
    FROM_GROUND_AREA      = 6,
    FROM_GROUND_AREA_HOT  = 7,
    LANDING               = 8,
    LANDING_REFUAR        = 9,
    OFF_ROAD              = 10,
    ON_ROAD               = 11,
    RANK                  = 12,
    CONE                  = 13,
    VEE                   = 14,
    DIAMOND               = 15,
    ECHELON_LEFT          = 16,
    ECHELON_RIGHT         = 17,
    CUSTOM                = 18,
    ON_RAILROADS          = 19,
}

---ROE by domain. A plain namespace table -- the three below it are the enums,
---and they do NOT share values: air starts at WEAPON_FREE = 0 and the other two
---have no such rung. `AI.Option.<domain>.val.ROE` mirrored, same values.
enum.ROE = {}

---Air ROE. The full five -- an aircraft is the only thing that gets the two
---weapon-free rungs.
---@enum TGFB.Spawn.ROE.Air
enum.ROE.Air = {
    WEAPON_FREE           = 0,
    OPEN_FIRE_WEAPON_FREE = 1,
    OPEN_FIRE             = 2,
    RETURN_FIRE           = 3,
    WEAPON_HOLD           = 4,
}

---@enum TGFB.Spawn.ROE.Ground
enum.ROE.Ground = { OPEN_FIRE = 2, RETURN_FIRE = 3, WEAPON_HOLD = 4 }

---@enum TGFB.Spawn.ROE.Naval
enum.ROE.Naval = { OPEN_FIRE = 2, RETURN_FIRE = 3, WEAPON_HOLD = 4 }

---`AI.Option.Ground.val.ALARM_STATE` mirrored, same values.
---@enum TGFB.Spawn.Alarm_state
enum.Alarm_state = { AUTO = 0, GREEN = 1, RED = 2 }

---A warehouse-backed static's fuels -- DCS's `liquidType`, same values, which is
---also what `Warehouse:addLiquid` / `setLiquidAmount` take.
---@enum TGFB.Spawn.Liquid
enum.Liquid = {
    JETFUEL           = 0,
    AVIATION_GASOLINE = 1,
    MW50              = 2,
    DIESEL            = 3,
}

---A FARP writes heliport_*; a grass strip writes the same three under its own
---prefix. One static is never both -- the unit's category picks the spelling.
---@enum TGFB.Spawn.Heliport
enum.Heliport = { HELIPORT = 0, GRASS_AIRFIELD = 1 }

---Utils.Spawn.class -- every metatable this module registers, published for
---identity checks:
---
---     getmetatable(ac) == Utils.Spawn.class.Aircraft
---
---They construct NOTHING. `Utils.Spawn.Add(...):Set_*` is the only way in, and
---`Utils.Spawn.GET.*` the only way back to one.
---@class TGFB.Spawn.classes
---@field Select TGFB.Spawn.Select
---@field Aircraft TGFB.Spawn.Aircraft
---@field Aircraft_Task TGFB.Spawn.Aircraft.Task
---@field Aircraft_Payload TGFB.Spawn.Aircraft.Payload
---@field Aircraft_Props TGFB.Spawn.Aircraft.Props
---@field Aircraft_WP TGFB.Spawn.Aircraft.WP
---@field Aircraft_WP_info TGFB.Spawn.Aircraft.WP_info
---@field Aircraft_Unit TGFB.Spawn.Aircraft.Unit
---@field Aircraft_OVERWRITE TGFB.Spawn.Aircraft.OVERWRITE
---@field Aircraft_GET TGFB.Spawn.Aircraft.GET
---@field Aircraft_General_Settings TGFB.Spawn.Aircraft.General_Settings
---@field Ground TGFB.Spawn.Ground
---@field Ground_Task TGFB.Spawn.Ground.Task
---@field Ground_Unit TGFB.Spawn.Ground.Unit
---@field Ground_Unit_info TGFB.Spawn.Ground.Unit_info
---@field Ground_Train TGFB.Spawn.Ground.Train
---@field Ground_WP TGFB.Spawn.Ground.WP
---@field Ground_WP_info TGFB.Spawn.Ground.WP_info
---@field Ground_Props TGFB.Spawn.Ground.Props
---@field Ground_OVERWRITE TGFB.Spawn.Ground.OVERWRITE
---@field Ground_GET TGFB.Spawn.Ground.GET
---@field Ground_General_Settings TGFB.Spawn.Ground.General_Settings
---@field Ground_Spawn_Settings TGFB.Spawn.Ground.Spawn_Settings
---@field Ship TGFB.Spawn.Ship
---@field Ship_Task TGFB.Spawn.Ship.Task
---@field Ship_Unit TGFB.Spawn.Ship.Unit
---@field Ship_Unit_info TGFB.Spawn.Ship.Unit_info
---@field Ship_WP TGFB.Spawn.Ship.WP
---@field Ship_WP_info TGFB.Spawn.Ship.WP_info
---@field Ship_Carrier TGFB.Spawn.Ship.Carrier
---@field Ship_OVERWRITE TGFB.Spawn.Ship.OVERWRITE
---@field Ship_GET TGFB.Spawn.Ship.GET
---@field Ship_General_Settings TGFB.Spawn.Ship.General_Settings
---@field Ship_Spawn_Settings TGFB.Spawn.Ship.Spawn_Settings
---@field Static TGFB.Spawn.Static
---@field Static_Unit TGFB.Spawn.Static.Unit
---@field Static_Cargo TGFB.Spawn.Static.Cargo
---@field Static_FARP TGFB.Spawn.Static.FARP
---@field Static_Effect TGFB.Spawn.Static.Effect
---@field Static_OVERWRITE TGFB.Spawn.Static.OVERWRITE
---@field Static_GET TGFB.Spawn.Static.GET
---@field Static_General_Settings TGFB.Spawn.Static.General_Settings
---@field Static_Spawn_Settings TGFB.Spawn.Static.Spawn_Settings

--#endregion

--#region Utils.Spawn.GET and .Lookups

---From a THING that EXISTS in the mission to the class that models it.
---
---     GET.Aircraft(group_or_name, strict)
---
---It is looked up in the spawn store first and COPIED, so what comes back
---carries the route, the loadout and the settings the group was BUILT with
---rather than the fraction the runtime API can answer for. A group this system
---has never seen falls through to a live readback.
---
---`strict` is the `.OVERWRITE` LOCK: a copy that SPAWNS THE TABLE IT WAS PARSED
---FROM, whole -- a respawn. Without it the copy is rebuilt out of the builders,
---so `:Change_location` and the rest mean something -- a clone, or a teleport.
---
---A live handle or a name, and nothing else. Raw ME tables are NOT accepted:
---everything off the mission file arrives already parsed, as a class, from
---`env.mission`.
---@class TGFB.Spawn.GET
local Spawn_GET = {}

---@param from Group|string
---@param strict? boolean
---@return TGFB.Spawn.Aircraft|nil
function Spawn_GET.Aircraft(from, strict) end

---@param from Group|string
---@param strict? boolean
---@return TGFB.Spawn.Ground|nil
function Spawn_GET.Ground(from, strict) end

---@param from Group|string
---@param strict? boolean
---@return TGFB.Spawn.Ship|nil
function Spawn_GET.Ship(from, strict) end

---A static is looked up by its UNIT id: `StaticObject:getID()` hands back the
---unit half of a static's identity, never the group half.
---@param from StaticObject|string
---@param strict? boolean
---@return TGFB.Spawn.Static|nil
function Spawn_GET.Static(from, strict) end

---The type-name tests the spawn system runs, reachable without a class. Every
---one reads the process-wide unit DB, so none of them needs a mission.
---@class TGFB.Spawn.Lookups
local Spawn_Lookups = {}

---@param type_name string
---@return boolean
function Spawn_Lookups.Is_Carrier(type_name) end

---@param type_name string
---@return boolean
function Spawn_Lookups.Is_FARP(type_name) end

---@param type_name string
---@return boolean
function Spawn_Lookups.Is_Cargo(type_name) end

---Anything that rides on rails at all. The other two split it: what can pull,
---and what has to be pulled.
---@param type_name string
---@return boolean
function Spawn_Lookups.Is_Train(type_name) end

---@param type_name string
---@return boolean
function Spawn_Lookups.Is_Locomotive(type_name) end

---@param type_name string
---@return boolean
function Spawn_Lookups.Is_Wagon(type_name) end

---nil for a type the DB does not know.
---@param type_name string
---@return TGFB.Spawn.Category|nil
function Spawn_Lookups.Category_of(type_name) end

--#endregion

--#region injected DCS class methods

-- Loading the toolbox plants these on the DCS class tables, beside the other
-- UTILS_* helpers (see API/utils.lua). They are declared here because they are
-- the spawn system's half of that block -- they are NOT fields of any table
-- this file describes.

---The spawn class that would rebuild this group: what it was spawned with when
---this system spawned it, else its description read back out of env.mission.
---
---The class keeps the group's ids, so `:Spawn()` on it lands on the same
---identity -- call `.OVERWRITE:Fresh_IDS()` first to make a copy instead.
---@class Group
---@field UTILS_Get_Spawn_Template fun(self: Group): TGFB.Spawn.Aircraft|TGFB.Spawn.Ship|TGFB.Spawn.Ground|nil

---The same, off any unit of the group -- it is the GROUP that gets rebuilt.
---@class Unit
---@field UTILS_Get_Spawn_Template fun(self: Unit): TGFB.Spawn.Aircraft|TGFB.Spawn.Ship|TGFB.Spawn.Ground|nil

---@class StaticObject
---@field UTILS_Get_Spawn_Template fun(self: StaticObject): TGFB.Spawn.Static|nil

--#endregion
