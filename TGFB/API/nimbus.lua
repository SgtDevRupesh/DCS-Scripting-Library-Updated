---@meta tgfb.nimbus
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- require("tgfb.nimbus")  ->  the NimbusPulse coordinator API.
--
-- Source of truth: src/Modules/Nimbus_Wrapping/spawn.cpp (luaopen_tgfb_nimbus)
-- and src/Modules/Nimbus_Wrapping/include/Nimbus.hpp, which follow the OpenAPI
-- document behind https://docs.nimbuspulse.com/reference.
--
--     local nimbus = require("tgfb.nimbus")
--     local srv    = nimbus.Server()            -- NIMBUS_SERVER_ID
--
--     srv:Send_chat("restart in 5 minutes")     -- fire and forget
--     srv:Get(function (r)
--         if not r.ok then return env.info(r.error) end
--         for _, p in pairs(r.data.runtime.players.all) do ... end
--     end)
--
-- ASYNC. Every call returns `true` once queued, or `false, err` when its
-- arguments are refused before anything is queued. The callback runs later, on
-- the sim thread, with a TGFB.Nimbus.Reply. A failed call with no callback is
-- logged.
--
-- The api key and server id come from the OS environment (NIMBUS_API_KEY,
-- NIMBUS_SERVER_ID); nothing here takes a key. Mission scripting state only --
-- anywhere else every call answers `false, err`.
--
-- `data` is the coordinator's JSON as-is, so every string enum below is the
-- Nimbus spelling ("Sinai", not DCS's "SinaiMap").
-- ---------------------------------------------------------------------------

--#region enums

---@alias TGFB.Nimbus.Region "de"|"us"|"invalid"
---@alias TGFB.Nimbus.Billing_type "hourly"|"monthly"
---@alias TGFB.Nimbus.Terrain "Afghanistan"|"Caucasus"|"Falklands"|"Iraq"|"Kola"|"MarianaIslands"|"MarianaIslandsWWII"|"Nevada"|"Normandy"|"PersianGulf"|"Sinai"|"Syria"|"TheChannel"|"GermanyCW"
---@alias TGFB.Nimbus.Mod "srs"|"tacview"|"olympus"|"lotatc"|"webconsole"|"enhanced_metrics"|"a_4e_c"|"bronco_ov_10a"|"real_weather"|"sr_ea_proxy"
---@alias TGFB.Nimbus.Permission "instance:view"|"instance:actions"|"instance:chat"|"instance:players:manage"|"instance:missions"|"instance:settings"|"instance:infrastructure"|"instance:mods"|"instance:scheduled_tasks"|"instance:file:read"|"instance:file:write"
---@alias TGFB.Nimbus.Comparison "Equal"|"NotEqual"|"GreaterThan"|"GreaterThanOrEqual"|"LessThan"|"LessThanOrEqual"
---@alias TGFB.Nimbus.Runtime_action "StartingMission"|"StartingServer"

--#endregion

--#region replies

---What every callback receives.
---@class TGFB.Nimbus.Reply
---@field ok boolean          2xx and no error
---@field status integer      HTTP status; 0 when nothing reached the coordinator
---@field error string|nil    transport error, local refusal, or "HTTP 404: <message>"
---@field data any            decoded JSON body, when there was one
---@field body string|nil     the raw body, only when it was not JSON (Download_file)

---@class TGFB.Nimbus.Reply.Instance : TGFB.Nimbus.Reply
---@field data TGFB.Nimbus.Instance|nil

---@class TGFB.Nimbus.Reply.Instances : TGFB.Nimbus.Reply
---@field data TGFB.Nimbus.Instance[]|nil

---@class TGFB.Nimbus.Reply.Trigger : TGFB.Nimbus.Reply
---@field data TGFB.Nimbus.Trigger|nil

---@class TGFB.Nimbus.Reply.Triggers : TGFB.Nimbus.Reply
---@field data TGFB.Nimbus.Trigger[]|nil

---@class TGFB.Nimbus.Reply.Files : TGFB.Nimbus.Reply
---@field data TGFB.Nimbus.File_list|nil

---@alias TGFB.Nimbus.Callback fun(r: TGFB.Nimbus.Reply)

--#endregion

--#region shapes (as the coordinator sends them)

---@class TGFB.Nimbus.Player
---@field id integer          DCS net player id -- what Kick / Ban take
---@field name string
---@field ucid string
---@field ipaddr string
---@field lang string
---@field slot string
---@field side integer        0 spectators, 1 red, 2 blue
---@field ping integer
---@field score integer
---@field started boolean

---@class TGFB.Nimbus.Banned_player
---@field ucid string
---@field name string
---@field ipaddr string
---@field reason string
---@field banned_from integer
---@field banned_until integer

---@class TGFB.Nimbus.Players
---@field all table<string, TGFB.Nimbus.Player>
---@field banned TGFB.Nimbus.Banned_player[]

---@class TGFB.Nimbus.Mission_info
---@field mission_filename string
---@field mission_name string
---@field mission_description string
---@field mission_time number
---@field result_blue integer|nil
---@field result_red integer|nil

---@class TGFB.Nimbus.Advanced_settings
---@field allow_change_skin boolean
---@field allow_change_tailno boolean
---@field allow_dynamic_radio boolean
---@field allow_object_export boolean
---@field allow_ownship_export boolean
---@field allow_players_pool boolean
---@field allow_sensor_export boolean
---@field allow_trial_only_clients boolean
---@field bluePassword string|nil
---@field bluePasswordHash string|nil
---@field redPassword string|nil
---@field redPasswordHash string|nil
---@field client_inbound_limit integer
---@field client_outbound_limit integer
---@field disable_events boolean
---@field event_Connect boolean
---@field event_Crash boolean
---@field event_Ejecting boolean
---@field event_Kill boolean
---@field event_Role boolean
---@field event_Takeoff boolean
---@field maxPing integer
---@field pause_on_load boolean
---@field pause_without_clients boolean
---@field resume_mode integer   net.resume: 0 manual, 1 on load, 2 with clients
---@field server_can_screenshot boolean
---@field voice_chat_server boolean

---The whole server settings document. `Save_settings` REPLACES it, so every
---field is required -- read `runtime.settings` off `Get`, change it, send it back.
---@class TGFB.Nimbus.Server_settings
---@field name string
---@field description string
---@field password string
---@field bind_address string
---@field port integer
---@field maxPlayers integer
---@field mode integer          net.game_mode: 0 mission, 1 LMS, 2 conquest, 3 TDM
---@field isPublic boolean
---@field listLoop boolean
---@field listShuffle boolean
---@field listStartIndex integer
---@field missionList string[]
---@field require_pure_clients boolean
---@field require_pure_models boolean
---@field require_pure_scripts boolean
---@field require_pure_textures boolean
---@field advanced TGFB.Nimbus.Advanced_settings

---@class TGFB.Nimbus.Runtime
---@field missionList string[]
---@field missionTheatres string[]
---@field listStartIndex integer
---@field listShuffle boolean
---@field listLoop boolean
---@field players TGFB.Nimbus.Players
---@field server_id integer
---@field ip string
---@field settings TGFB.Nimbus.Server_settings
---@field mission_info TGFB.Nimbus.Mission_info
---@field last_full_update integer
---@field paused boolean
---@field current_action TGFB.Nimbus.Runtime_action|nil

---@class TGFB.Nimbus.Dcs_settings
---@field initial_server_name string
---@field initial_server_password string
---@field initial_max_players integer
---@field enable_io boolean
---@field enable_os boolean
---@field enable_lfs boolean
---@field initial_use_voice_chat boolean

---@class TGFB.Nimbus.Instance
---@field id string
---@field node_id string
---@field user_id string
---@field product_id string
---@field game_type "dcs"
---@field billing_type TGFB.Nimbus.Billing_type
---@field port integer
---@field webgui_port integer
---@field ftp_port integer
---@field ftp_username string
---@field ftp_password string
---@field status string|table   "ServerStarted", or { ServerStopped = { was_error = b, reason = ... } }, ...
---@field want_delete boolean
---@field wanted_terrains TGFB.Nimbus.Terrain[]
---@field rented_at integer
---@field rented_until integer|nil
---@field active_mods string[]
---@field subscription_cancel_at_period_end boolean
---@field subscription_overdue boolean
---@field created_at string
---@field pid integer|nil
---@field dcs_settings TGFB.Nimbus.Dcs_settings|nil
---@field region TGFB.Nimbus.Region
---@field ip string
---@field domain string
---@field runtime TGFB.Nimbus.Runtime|nil

---@class TGFB.Nimbus.File_info
---@field name string
---@field path string
---@field is_directory boolean
---@field size integer|nil
---@field modified integer|nil

---@class TGFB.Nimbus.File_list
---@field current_path string
---@field files TGFB.Nimbus.File_info[]

--#endregion

--#region requests

---@class TGFB.Nimbus.Create_server
---@field region TGFB.Nimbus.Region
---@field product_id string
---@field billing_type TGFB.Nimbus.Billing_type
---@field settings TGFB.Nimbus.Dcs_settings
---@field active_mods string[]
---@field wanted_terrains TGFB.Nimbus.Terrain[]

---@class TGFB.Nimbus.Edit_settings
---@field enable_io boolean
---@field enable_os boolean
---@field enable_lfs boolean

---@class TGFB.Nimbus.Change_mods
---@field install_mods? TGFB.Nimbus.Mod[]
---@field uninstall_mods? TGFB.Nimbus.Mod[]

---@class TGFB.Nimbus.Condition.PlayerCount
---@field type "PlayerCount"
---@field config { operator: TGFB.Nimbus.Comparison, threshold: integer }

---@class TGFB.Nimbus.Condition.OnEvent
---@field type "OnEvent"
---@field config { event_type: string }

---@class TGFB.Nimbus.Condition.Schedule
---@field type "Schedule"
---@field config { cron_expression: string }

---@alias TGFB.Nimbus.Condition TGFB.Nimbus.Condition.PlayerCount|TGFB.Nimbus.Condition.OnEvent|TGFB.Nimbus.Condition.Schedule

---@class TGFB.Nimbus.Action.Restart
---@field type "RestartInstance"

---@class TGFB.Nimbus.Action.Stop
---@field type "StopInstance"

---@class TGFB.Nimbus.Action.Lua
---@field type "ExecuteLuaScript"
---@field params { script: string }

---@class TGFB.Nimbus.Action.Chat
---@field type "SendChatMessage"
---@field params { message: string }

---@alias TGFB.Nimbus.Action TGFB.Nimbus.Action.Restart|TGFB.Nimbus.Action.Stop|TGFB.Nimbus.Action.Lua|TGFB.Nimbus.Action.Chat

---@class TGFB.Nimbus.Create_trigger
---@field name string
---@field description? string
---@field condition TGFB.Nimbus.Condition
---@field action TGFB.Nimbus.Action

---@class TGFB.Nimbus.Trigger : TGFB.Nimbus.Create_trigger
---@field id string|nil
---@field instance_id string
---@field created_at string
---@field updated_at string
---@field last_executed_at string|nil

--#endregion

--#region a server

---One game server, by id. Every method is `(args..., callback?)` and returns
---`true` once queued, or `false, err`.
---@class TGFB.Nimbus.Server
local Server = {}

---@return string id
function Server:Id() end

---@param cb? fun(r: TGFB.Nimbus.Reply.Instance)
---@return boolean queued, string|nil err
function Server:Get(cb) end

---Only enable_io / enable_os / enable_lfs can be changed here. Takes
---`{ settings = {...} }` or the settings table on its own.
---@param settings TGFB.Nimbus.Edit_settings|{ settings: TGFB.Nimbus.Edit_settings }
---@param cb? fun(r: TGFB.Nimbus.Reply.Instance)
---@return boolean queued, string|nil err
function Server:Edit(settings, cb) end

---Deletes the server. For good.
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Delete(cb) end

---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Chat_history(cb) end

---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Start(cb) end

---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Stop(cb) end

---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Restart(cb) end

---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Full_restart(cb) end

---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Update(cb) end

---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Reactivate(cb) end

---The server must be stopped.
---@param terrains TGFB.Nimbus.Terrain[]
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Change_terrains(terrains, cb) end

---@param player_id integer   net player id
---@param ucid string
---@param reason string
---@param period integer      seconds
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Ban(player_id, ucid, reason, period, cb) end

---@param player_id integer   net player id
---@param reason string
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Kick(player_id, reason, cb) end

---@param paths string[]
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Add_missions(paths, cb) end

---@param ids integer[]
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Delete_missions(ids, cb) end

---@param mission_id integer
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Select_mission(mission_id, cb) end

---@param mission_id integer
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Start_mission(mission_id, cb) end

---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Pause(cb) end

---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Resume(cb) end

---`all` defaults to true and may be left out: `srv:Send_chat(msg, cb)`.
---@param msg string
---@param all? boolean
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
---@overload fun(self: TGFB.Nimbus.Server, msg: string, cb?: TGFB.Nimbus.Callback): boolean, string|nil
function Server:Send_chat(msg, all, cb) end

---Replaces the whole settings document -- see TGFB.Nimbus.Server_settings.
---@param settings TGFB.Nimbus.Server_settings
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Save_settings(settings, cb) end

---@param path? string   default: root
---@param cb? fun(r: TGFB.Nimbus.Reply.Files)
---@return boolean queued, string|nil err
---@overload fun(self: TGFB.Nimbus.Server, cb?: fun(r: TGFB.Nimbus.Reply.Files)): boolean, string|nil
function Server:List_files(path, cb) end

---Directories are deleted recursively.
---@param path string
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Delete_file(path, cb) end

---@param path string
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Create_directory(path, cb) end

---The file comes back as `r.body`.
---@param path string
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Download_file(path, cb) end

---@param source string
---@param destination string
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Move_file(source, destination, cb) end

---100 MB limit. `file_name` defaults to the last segment of `path`.
---@param path string
---@param content string
---@param file_name? string
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
---@overload fun(self: TGFB.Nimbus.Server, path: string, content: string, cb?: TGFB.Nimbus.Callback): boolean, string|nil
function Server:Upload_file(path, content, file_name, cb) end

---The server must be stopped.
---@param mods TGFB.Nimbus.Change_mods
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Change_mods(mods, cb) end

---@param mod TGFB.Nimbus.Mod
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Show_mod(mod, cb) end

---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Srs_clients(cb) end

---@param guid string
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Srs_kick(guid, cb) end

---@param guid string
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Srs_ban(guid, cb) end

---Needs the WebConsole mod active.
---@param code string
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Webconsole_execute(code, cb) end

---CPU, RAM, players, server FPS. `period` is passed through as the spec's
---`periode` query value.
---@param period? string
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
---@overload fun(self: TGFB.Nimbus.Server, cb?: TGFB.Nimbus.Callback): boolean, string|nil
function Server:Resources(period, cb) end

---@param cb? fun(r: TGFB.Nimbus.Reply.Triggers)
---@return boolean queued, string|nil err
function Server:List_triggers(cb) end

---@param trigger TGFB.Nimbus.Create_trigger
---@param cb? fun(r: TGFB.Nimbus.Reply.Trigger)
---@return boolean queued, string|nil err
function Server:Create_trigger(trigger, cb) end

---@param trigger_id string
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function Server:Delete_trigger(trigger_id, cb) end

--#endregion

--#region the module

---@class TGFB.NimbusModule
local nimbus = {}

---A server handle. No id means NIMBUS_SERVER_ID.
---@param id? string
---@return TGFB.Nimbus.Server|nil server
---@return string|nil err
function nimbus.Server(id) end

---NIMBUS_SERVER_ID, or nil when it is not set.
---@return string|nil
function nimbus.Server_id() end

---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function nimbus.Health(cb) end

---@param cb? fun(r: TGFB.Nimbus.Reply.Instances)
---@return boolean queued, string|nil err
function nimbus.List_servers(cb) end

---@param request TGFB.Nimbus.Create_server
---@param cb? TGFB.Nimbus.Callback
---@return boolean queued, string|nil err
function nimbus.Create_server(request, cb) end

---The last call reached the coordinator.
---@return boolean
function nimbus.Online() end

---One line fit for a log.
---@return string
function nimbus.Status() end

---@return integer
function nimbus.In_flight() end

---Queued calls complete with error "cancelled"; the one in flight is aborted.
function nimbus.Cancel_all() end

---Does nothing but hand the module back -- there is no OG global for Nimbus.
---@return TGFB.NimbusModule self
function nimbus.setup() end

--#endregion

return nimbus
