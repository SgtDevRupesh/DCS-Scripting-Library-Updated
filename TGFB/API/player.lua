---@meta tgfb.player
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- require("tgfb.player")  ->  the player handeler + the dynamic menu system.
--
-- Source of truth: src/Modules/Tools/modules/Player Handeler/Spawn.cpp
-- (luaopen_tgfb_player) and .../include/Players_system.hpp.
--
-- Loading the module IS the OG script's file scope: it boots the C++ System
-- (the register loop, the world events, the per-player loop) and hands back one
-- table holding every OG global.
--
--     local PH = require("tgfb.player")
--
--     Player_Handeler    = PH.Player_Handeler
--     GameInfoDB         = PH.GameInfoDB
--     Player_Menu_system = PH.Player_Menu_system
--
-- DEVIATIONS from the OG, all deliberate:
--  * enum.MC_event / enum.Cargo_event are 0-BASED (the OG counted from 1).
--    Handlers get the same values these tables show, so symbolic compares work
--    unchanged; hardcoded magic numbers do not.
--  * Menu objects are ID handles. A menu deleted under a script warns and
--    no-ops where the OG's wiped table errored.
--  * performace.Cargo and performace.All_current_nearby_cargo stay empty --
--    that bookkeeping is private to the C++ cargo loop now.
--  * Config.bad_words is a SNAPSHOT on read; assign a whole new table to
--    change it (table.insert into a read copy is invisible to the DLL).
--  * TGFB.DEBUG is PH.DEBUG. An existing TGFB global is still bridged, but the
--    module never creates one.
-- ---------------------------------------------------------------------------

--#region enums

---Multi-crew events. 0-based (OG was 1-based).
---@enum TGFB.MC_event
local MC_event = {
    MC_Join   = 0,
    MC_Killed = 1,
    MC_Eject  = 2,
    MC_Leave  = 3,
    P_Leave   = 4, --- OG key spelling
    P_Eject   = 5,
    P_Killed  = 6,
    P_Crashed = 7,
}

---Cargo events. 0-based (OG was 1-based).
---@enum TGFB.Cargo_event
local Cargo_event = {
    Cargo_load       = 0,
    Cargo_unload     = 1,
    Cargo_Sling_Hook = 2,
    Cargo_Drop       = 3,
    Cargo_land       = 4,
    Cargo_Destroy    = 5,
}

---The Location string a failure is reported under. Value == its own name,
---except Loop, whose OG value is lower-case "loop".
---@enum TGFB.Err_handeling
local Err_handeling = {
    init_player_vars        = "init_player_vars",
    init_player_vars_rejoin = "init_player_vars_rejoin",
    Player_leave            = "Player_leave",
    Mission_Join_check      = "Mission_Join_check",
    Menus                   = "Menus",
    Multi_crew_event        = "Multi_crew_event",
    Player_loop             = "Player_loop",
    Player_reset            = "Player_reset",
    Slot_pre_join           = "Slot_pre_join",
    Slot_join               = "Slot_join",
    Event_Player_Spawn      = "Event_Player_Spawn",
    Event_Player_Leave_un   = "Event_Player_Leave_un",
    Event_Player_died       = "Event_Player_died",
    Event_Player_takeoff    = "Event_Player_takeoff",
    Event_Player_land       = "Event_Player_land",
    Event_Player_Killed_un  = "Event_Player_Killed_un",
    Event_Player_Shot_un    = "Event_Player_Shot_un",
    Event_Player_Cargo      = "Event_Player_Cargo",
    Loop                    = "loop",
}

---@class TGFB.Player.enum
---@field MC_event TGFB.MC_event  what a Config.Fun.MC_event handler is told happened
---@field Cargo_event TGFB.Cargo_event  what a Config.Fun.Cargo_event handler is told happened
---@field Err_handeling TGFB.Err_handeling  the Location names failures are reported under
---@field Menu table<string, string>  same key for key and value -- names of menu items you want the alias system to track. Writes land in the C++ registry.
local Player_enum = {}

--#endregion

--#region shapes

---DCS net.get_player_info() as the DLL keeps it.
---@class TGFB.Net_Info
---@field ping number    round-trip time to the server, ms
---@field side integer   coalition.side the player is on
---@field slot string    the slot id they occupy; "" while they sit in spectators
---@field id integer     server-session player id -- reused once they disconnect, so never key long-lived state on it
---@field name string    in-game name, which the player can change between joins
---@field ucid string    the account's permanent unique id. THIS is what you key on.
---@field started boolean  has the client finished loading in
---@field lang string    client language code
---@field ipaddr string  client address, as the server sees it

---One crew seat of a multi-crew unit.
---@class TGFB.Seat
---@field isAlive boolean   the occupant is still alive
---@field isEjected boolean the occupant has pulled the handle
---@field isPlayer boolean  a human sits here rather than the AI
---@field isPresent boolean the seat is occupied at all
---@field playerName string name of whoever is in it, empty when nobody is
---@field role_display_name string  the readable seat name ("Pilot", "CPG") -- what Sync_Crew is keyed by
---@field role_id string    the engine's internal seat id

---@class TGFB.Player.Multi_crew
---@field slave boolean     this player is NOT the pilot -- they joined someone else's aircraft
---@field isEjected boolean this crew member has ejected
---@field isDead boolean    this crew member is dead while the aircraft may still be flying
---@field Pilot TGFB.Player|nil  the player in command; nil when this player IS the pilot or flies alone
---@field Sync_Crew table<string, TGFB.Player>  everyone else aboard, keyed by seat role_display_name

---@class TGFB.Player.Cargo
---@field Loaded table<integer, StaticObject>  cargo currently inside the aircraft, keyed by object id
---@field Sling StaticObject|nil  what is on the hook right now; nil when nothing is slung

--#endregion

--#region Player

---One player. This IS the C++ Player userdata -- the same object every
---Config.Fun handler is handed as `self`.
---
---Custom fields work as they did in the OG: `self.MyThing = x` inside
---Fun.init_player_vars stores per-player state, kept in an extension row
---keyed on the Player for as long as the state lives.
---@class TGFB.Player
---@field Admin boolean  this player is in Global.Admins -- the flag every admin-only branch tests
---@field Menu boolean   are this player's menus currently built? Update_menu / Reset_player clear it, make_menu sets it.
---@field new boolean               OG field name -- true on the player's FIRST join
---@field net TGFB.Net_Info         read-only snapshot
---@field Un Unit|nil               the player's unit; writable, as the OG event code assigned it
---@field Unit_ID integer|nil       OG name -- it holds the GROUP id
---@field TO vec3                   runway takeoff point; a zeroed vec3 until the first runway takeoff (the OG left it nil)
---@field Multi_crew TGFB.Player.Multi_crew  who else is aboard, and whether this player is flying it
---@field Menu_items TGFB.Menu|nil  the root menu of this player
---@field Menu_lookup table<string, TGFB.Menu>  alias -> menu
---@field Cargo TGFB.Player.Cargo|nil  nil when the unit has no transport attribute
---@field [string] any              anything else you stash on the player
local Player = {}

---Chat message to this player only.
---@param MSG string|number
---@param Time? integer  seconds on screen, default 5
---@param Force? boolean default false -- push it through even when the player has messages muted
function Player:Sent_MSG(MSG, Time, Force) end

---Tear the menus down so they get rebuilt on the next pass -- how you make an
---F10 entry whose name or contents just changed show up. With no argument it
---takes the whole Menu_items tree; pass a menu, its ID or an alias to redo one
---branch.
---@param M? TGFB.Menu|integer|string  the menu, its ID, or an alias
function Player:Update_menu(M) end

---Wipe everything that belonged to the unit the player was just in: fires
---Config.Fun.Player_reset, deletes the menu tree and its aliases, destroys any
---cargo this player had dropped and drops the Cargo struct, unhooks the unit
---from the lookups (Un and Unit_ID go nil) and clears the multi-crew state.
---
---The DLL calls this itself on death, ejection and slot change. The player
---record survives -- it is the SLOT that is being let go.
function Player:Reset_player() end

---Build this player's root menu: flips Menu true and calls
---Config.Fun.Menu_builder, which is where your own Add_menu / Add_Command
---calls belong. No unit, no menu -- it returns silently.
function Player:make_menu() end

---Is the player sitting on the field? At an airdrome that means inside one of
---the runway strips (margins included, so overruns count); at a FARP or on a
---carrier there are no strips, so it falls back to the airbase circle.
---False whenever the player has no unit.
---@return boolean
function Player:Is_on_runway() end

---Can this airframe carry cargo at all -- i.e. does the unit have the
---"Transports" or "Transport helicopters" attribute? This is what decides
---whether the player gets a Cargo struct in the first place.
---@return boolean
function Player:Can_Do_cargo() end

---Nearest airbase. nil (with a warning) when the player has no unit -- the OG
---errored inside the caller's xpcall here.
---@return Airbase|nil
function Player:get_AB() end

---Fire a multi-crew event on this player.
---@param E TGFB.MC_event
function Player:MC_event(E) end

---Every seat of the player's multi-crew unit. Empty when there is no unit.
---@return TGFB.Seat[]
function Player:MC_Get_Seats() end

---Fire a cargo event by hand -- it lands in Config.Fun.Cargo_event exactly as
---the DLL's own cargo loop would raise it. No-op when the player has no cargo
---capability.
---@param ID TGFB.Cargo_event
---@param Static Object
function Player:sent_cargo_event(ID, Static) end

---Claim a static as cargo THIS player dropped: it goes on the player's dropped
---list and into performace.All_current_dropped_cargo, which is what later ties
---the crate back to whoever put it there. Reset_player destroys whatever is
---still on that list.
---@param Static Object
function Player:Cargo_drop_add(Static) end

---Let go of a dropped crate again -- off this player's list and out of the
---global lookup. The object itself is left alone.
---@param Static Object
function Player:Cargo_drop_remove(Static) end

---Every cargo close enough for this player to pick up: the sling-loadable ones
---and the ones loadable into a transport aircraft, merged and keyed by object
---id, dead handles filtered out.
---@return table<integer, StaticObject>
function Player:Get_nearby_cargo() end

--#endregion

--#region Config / Global

---Assignment IS registration. `Config.Fun.X = f` is the OG `= f`: it REPLACES
---every handler on that slot, C++ ones included. `Config.Fun.X = nil` clears
---it. Reading back yields the exact function you assigned, or `true` when only
---C++ handlers sit on the slot -- so `if Config.Fun.X then` stays honest.
---
---Every handler is called with the Player as its first argument (the OG
---`fun(self, ...)`). Assigning a name that is not a slot logs an error and
---registers nothing.
---@class TGFB.Config.Fun
---@field init_player_vars fun(self: TGFB.Player)|nil
---@field init_player_vars_rejoin fun(self: TGFB.Player)|nil
---@field Player_leave fun(self: TGFB.Player)|nil
---@field Join_check fun(self: TGFB.Player)|nil
---@field Menu_builder fun(self: TGFB.Player)|nil
---@field MC_event fun(self: TGFB.Player, event: TGFB.MC_event)|nil
---@field Player_loop fun(self: TGFB.Player)|nil
---@field Player_reset fun(self: TGFB.Player)|nil
---@field Slot_join_init fun(self: TGFB.Player)|nil
---@field Slot_join fun(self: TGFB.Player)|nil
---@field Event_spawn fun(self: TGFB.Player)|nil
---@field Event_leave fun(self: TGFB.Player)|nil
---@field Event_die fun(self: TGFB.Player, ejected: boolean)|nil
---@field Event_take_off fun(self: TGFB.Player)|nil
---@field Event_land fun(self: TGFB.Player)|nil
---@field Event_Kill fun(self: TGFB.Player, event: TGFB.Kill_event)|nil  the DCS S_EVENT_KILL table, rebuilt
---@field Event_Shot fun(self: TGFB.Player, weapon: Weapon)|nil
---@field Cargo_event fun(self: TGFB.Player, event: TGFB.Cargo_event, cargo: Object)|nil

---The S_EVENT_KILL table, rebuilt.
---
---The C++ event payload is a struct with no Lua identity, so the handler is
---handed a table with the DCS field names and the objects back as their RAW
---handles -- `event.target:getName()` keeps working in a ported script.
---@class TGFB.Kill_event
---@field id world.event      always S_EVENT_KILL
---@field time number
---@field initiator Unit      the player who got the kill
---@field weapon Weapon
---@field target Unit
---@field weapon_name string

---@class TGFB.Config
---@field Fun TGFB.Config.Fun  the handler slots -- see above
---@field Mods_list table<string, boolean>  typenames this server allows, keyed by typename. Assignable whole or per key; only read while Enable_Other_Mods is on.
---@field Enable_static boolean  leave a static wreck behind when a player abandons a slot low, slow and off the runway (a ship deck always triggers it, gate or no gate). Default true.
---@field Enable_Other_Mods boolean  kick players out of slots whose typename is not in Mods_list; admins keep theirs. Default FALSE in the port, where the OG defaulted it true -- the OG seeded the allowed list from the unit DB, which is not on the C++ side yet, so turning this on today unslots everyone.
---@field Enable_Runway_TO boolean  the OG runway-takeoff gate. Stored and assignable, but nothing in the port reads it yet -- Player.TO is recorded on every runway takeoff regardless.
---@field bad_words string[]  reads are SNAPSHOTS -- assign a whole table to change it
local Config = {}

---Alternate indexes onto the players the DLL owns. Keyed READS work exactly
---like the OG; writes are DLL bookkeeping now and are dropped with a warning.
---pairs() over these finds nothing -- iterate GameInfoDB instead.
---@class TGFB.Performace
---@field name table<string, TGFB.Player>
---@field unit table<integer, TGFB.Player>
---@field MC_Seat_lookup table<string, TGFB.Player>
---@field Static_replacement table<string, StaticObject>
---@field All_current_Sling_load table<integer, TGFB.Player>
---@field All_current_dropped_cargo table<integer, TGFB.Player>
---@field Cargo table  OG per-player staging table; private to the C++ cargo loop now, stays empty
---@field All_current_nearby_cargo table  same

---Admins and Banned take a whole table (`Global.Admins = { ... }`, which
---REPLACES the list) as well as single keys (`Global.Admins[ucid] = name`,
---`= nil` to drop one). Both are ucid-keyed -- DEVIATION: the OG walked Admins
---as name -> ucid, which never matched a ucid-keyed mission table. The forced
---owner entry is re-seeded on every whole-table assignment. pairs() finds
---nothing (Lua 5.1, no __pairs); index by ucid instead.
---@class TGFB.Player_Handeler.Global
---@field All_players table<string, TGFB.Player>  every player this mission, keyed by ucid; never pruned
---@field performace TGFB.Performace  OG spelling
---@field Admins table<string, string>  ucid -> name; writable
---@field Banned table<string, string>  ucid -> reason; writable
---@field Audio_MC_event table  plain script-owned table
---@field enum TGFB.Player.enum
---@field Config TGFB.Config
local Global = {}

--#endregion

--#region Menu (Player_Menu_system)

---A menu HANDLE, not the menu itself: menus are deleted and rebuilt on every
---Update_menu, so the handle resolves through the registry on each call. A
---stale handle warns and no-ops instead of crashing.
---
---Custom fields on menu objects are NOT supported by the DLL port.
---@class TGFB.Menu
---@field String_name string  the last resolved name; writable
---@field childs table<integer, TGFB.Menu>|nil
local Menu = {}

---A menu name: a fixed string, or a generator re-run on every refresh. The
---generator is handed `Remake` (true on a refresh) and, on a remake only,
---itself as `Self_f`.
---@alias TGFB.MenuName string|number|fun(Remake: boolean, Self_f: function|nil): string

---Add a submenu. Returns the RESULTING menu, which is not necessarily self
---(child creation, the "More -> " overflow walk).
---@param Name? TGFB.MenuName
---@return TGFB.Menu
function Menu:Add_menu(Name) end

---Add a clickable command.
---@generic A
---@param Name? TGFB.MenuName
---@param Func? fun(args: A)
---@param Args? A  baked into the closure and passed to Func on click
---@return TGFB.Menu
function Menu:Add_Command(Name, Func, Args) end

---Generate a block of index submenus counting up to `Index`.
---@param Index? integer
---@param Name? string|number|fun(start: integer, stop: integer, digits: integer): string  a failing generator falls back to "start - end"
---@return TGFB.Menu[]  the leaf menus
function Menu:Index_till_number(Index, Name) end

---Redraw this menu and everything under it -- which is what re-runs any
---generator function used as a name, so a dynamic label picks up its new text.
---Returns self.
---@param Silent? boolean  default false -- true keeps it out of the debug log
---@return TGFB.Menu self
function Menu:ReFresh(Silent) end

---Remove this menu and its children from the player's F10 radio menu. The
---handle stays usable but resolves to nothing; siblings pack down to close the
---gap.
---@param Silent? boolean  default false -- true keeps it out of the debug log
function Menu:Delete(Silent) end

---Register an alias for this menu (reachable through Player.Menu_lookup and
---Player:Update_menu(alias)). Returns self.
---@param Alias string|number
---@return TGFB.Menu self
function Menu:Add_Lookup(Alias) end

---Start a name walk that keeps chaining after a miss instead of erroring.
---@return TGFB.Menu.Check
function Menu:check() end

---The sibling one slot up on the same page, skipping empty slots. At the top
---of a page you get the PARENT instead, and the root menu returns itself --
---the walk never falls off the tree.
---@return TGFB.Menu
function Menu:Get_previous() end

---The sibling one slot down on the same page, skipping empty slots and
---stopping at the "More -> " slot. Nothing below it returns self; on the root
---it steps into the first child.
---@return TGFB.Menu
function Menu:Get_next() end

---This menu's mission-wide unique id -- the handle you keep if you want to
---find it again later with Get_by_id or refresh it via Player:Update_menu(id).
---@return integer
function Menu:Get_ID() end

---Cap how many children this menu shows before it overflows into "More -> ".
---Returns self.
---@param N? integer  nil restores the default
---@return TGFB.Menu self
function Menu:Set_menu_limit(N) end

---Keep this page in index order, or stop paying for it. On (the default) a child
---that lands in a slot freed by an earlier Delete is put back where it was, which
---costs one remove + re-add of every entry behind it. Off, DCS keeps it wherever
---it stacked it and the freed slots are left behind -- the OG behaviour, for pages
---rebuilt often enough that the churn costs more than the order is worth. Children
---inherit it, so set it on the page that owns the churn. Returns self.
---@param Keep? boolean  nil restores the default (true)
---@return TGFB.Menu self
function Menu:Set_keep_order(Keep) end

---Look a menu up by ID anywhere in the mission. Defaults to this menu's own
---ID.
---@param ID? integer
---@return TGFB.Menu|nil
function Menu:Get_by_id(ID) end

---Re-stack this page from Idx up so the F10 list reads in index order again.
---Every entry from Idx on is taken off and re-issued, lowest index first, because
---missionCommands only ever appends. Add_menu / Add_Command already call it after
---an insert; call it by hand only after moving things about yourself. A no-op when
---Set_keep_order is off.
---@param Idx? integer
function Menu:Shift_from(Idx) end

---Building a root menu from Lua is not supported -- it would be owned by
---nobody. Logs an error and returns nil; use Add_menu / Add_Command from
---Player.Menu_items.
---@deprecated
---@return nil
function Menu.new(...) end

---Dot-call, not a method: dump one line per menu of this player.
---@param player TGFB.Player
---@return string[]|nil
function Menu.Debug_players(player) end

---The chaining proxy Menu:check() returns.
---@class TGFB.Menu.Check
local Check = {}

---One hop down by name. Keeps chaining even after a miss.
---@param Name TGFB.MenuName
---@return TGFB.Menu.Check self
function Check:check(Name) end

---End the walk. nil when any hop missed.
---@return TGFB.Menu|nil
function Check:get() end

---End the walk with just a hit/miss.
---@return boolean
function Check:ok() end

--#endregion

--#region the module table

---The OG Player_Handeler class table: the statics plus .Global. Instances
---resolve these too, so `self.Global.enum...` works like the OG.
---@class TGFB.Player_Handeler : TGFB.Player
---@field Global TGFB.Player_Handeler.Global
local Player_Handeler = {}

---Find a connected player by their in-game name. A single indexed lookup, not
---a scan -- nil when nobody by that name is on the server.
---@param Name string
---@return TGFB.Player|nil
function Player_Handeler.get_player_byName(Name) end

---Find the player flying this unit -- the usual way into the player record
---from a DCS event, which hands you a unit and nothing else. Indexed by unit
---id; nil when the unit is AI or the handle is dead.
---@param Un Unit|Object
---@return TGFB.Player|nil
function Player_Handeler.get_player_byunit(Un) end

---@class TGFB.PlayerModule
---@field Player_Handeler TGFB.Player_Handeler
---@field Player_Menu_system TGFB.Menu
---@field GameInfoDB table<string, TGFB.Player>  CURRENTLY connected, keyed by ucid; a real table, so pairs() works
---@field Global TGFB.Player_Handeler.Global    == Player_Handeler.Global
---@field All_players table<string, TGFB.Player>  == Global.All_players
---@field Config TGFB.Config                    == Global.Config
---@field enum TGFB.Player.enum                 == Global.enum
---@field DEBUG boolean  OG TGFB.DEBUG -- live both ways, reads/writes the C++ gate
local PlayerModule = {}

---Puts the four OG names back where the OG file scope planted them:
---
---     Player_Handeler       the class table (statics + .Global)
---     Player_Menu_system    the menu class
---     GameInfoDB            table<ucid, Player>
---     TGFB                  the OG namespace, with DEBUG bridged live
---
---     require("tgfb.player").setup()
---
---The first three are straight assignments, exactly as the OG did them. TGFB
---follows the OG's `TGFB = TGFB or {}`: an existing table is kept and only gets
---the DEBUG bridge (and keeps whatever metatable it already had, in which case
---DEBUG stays on this module only).
---@return TGFB.PlayerModule self
function PlayerModule.setup() end

--#endregion

return PlayerModule
