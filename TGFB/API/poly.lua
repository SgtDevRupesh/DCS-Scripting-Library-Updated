---@meta tgfb.poly
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- require("tgfb.poly")  ->  the Poly_manager usertype table.
--
-- Source of truth: src/Modules/Tools/modules/Poly/spawn.cpp (luaopen_tgfb_poly)
-- and src/Modules/Tools/modules/Poly/include/Poly_system.hpp.
--
-- The returned table IS the metatable of every Poly_manager instance.
-- Also reachable as TGFB.Poly, and as the global `Poly_manager` after setup().
--
--     local Poly_manager = require("tgfb.poly").setup()
--     local zone         = Poly_manager:New("Batumi", Utils.Markers.Get_new())
--
--     if zone:Point_in_poly(unit:getPoint()) then ... end
--
-- A poly is ALWAYS one of two shapes, whatever it was built from:
--   Circle   a centre (`point`) + a radius
--   Multy    a centre + a ring (a Spline)
-- `type` says which; nothing else about the build survives.
--
-- Instances are USERDATA, not the OG's tables: the fields the OG marked private
-- (Poly / Radius / mk_id / name / time_id) are C++ privates now and only
-- reachable through the getters below. `point` is the one field a script can
-- still read and write directly.
--
-- Splines and points come back as Spline / Vec userdata, so the toolbox has to
-- be in the same state -- require("tgfb.poly") pulls it up for you.
-- ---------------------------------------------------------------------------

--#region instance

---A zone: a circle or a polygon, built from an object, a trigger zone, a
---waypoint route or a ring of points.
---@class TGFB.Poly
---@field type TGFB.Poly.type         which shape this ended up as
---@field point TGFB.Vec              the centre (a Circle on a unit keeps it updated)
local Poly = {}

---Is the point inside?
---
---Circle: `distance <= Radius * extra`. Multy: point-in-polygon on the ring,
---and `extra` is ignored there, exactly as the OG has it.
---@param vec3 TGFB.VecLike
---@param extra? number  radius multiplier, default 1 (Circle only)
---@return boolean
function Poly:Point_in_poly(vec3, extra) end

---The zone as a ring.
---
---Multy hands back its own ring. Circle builds one on the spot: a vertex about
---every 50 m, never fewer than 50 of them, at the centre's altitude. A zero
---radius yields a one-point spline.
---@return TGFB.Spline
function Poly:Get_poly() end

---Every airbase whose point falls inside the zone.
---
---OG shape kept: the table is KEYED ON the 2D distance from the zone centre to
---that airbase, so it is NOT an array -- walk it with `pairs`, not `ipairs`.
---@return table<number, Airbase>  distance -> airbase
function Poly:find_AB() end

---The name this zone was built from: the group / unit / airbase / trigger zone
---name, or "Table_Zone" when it came from a raw table or Spline.
---@return string
function Poly:get_name() end

---Circle: the radius. Multy: the distance from the centre to the furthest
---point of the ring.
---@return number
function Poly:get_radius() end

---Where the line from `vecs` to the centre crosses the zone's edge.
---
---Circle: the centre pushed `Radius` out along that direction. Multy: the
---first ring segment the ray hits, or the centre when it misses.
---@param vecs TGFB.VecLike
---@return TGFB.Vec
function Poly:Get_intersection(vecs) end

---Start the unit-follow loop: every 2 s the drawn circle and `point` are moved
---onto the unit this zone was named after, until the unit is gone.
---
---Started automatically by New() when a UNIT name was passed together with a
---marker id. The loop is torn down with the zone, so keep the zone alive (in a
---table, a field, an upvalue) for as long as you want it to run.
function Poly:Update_point_loop() end

--#endregion

--#region module

---@enum TGFB.Poly.type
local Poly_type = {
    Multy  = 1, -- a ring (a Spline)
    Circle = 2, -- a centre + a radius
}

---Anything New() accepts as its Zone:
---  * a string      -- a trigger zone's name, else a group / unit / airbase name
---  * a DCS object  -- Unit / Group / Airbase handle (must be alive)
---  * a table       -- `{ point = vec3, radius = number }`, i.e. a trigger zone
---  * a Spline      -- or a plain array of points: the ring itself
---@alias TGFB.Poly.ZoneLike string|Object|TGFB.TriggerZone|TGFB.SplineLike

---The module table, and the metatable of every instance.
---@class TGFB.PolyLib : TGFB.Poly
---@field enum { type: TGFB.Poly.type }
local Poly_manager = Poly

---Build a zone.
---
---What comes out depends on what goes in:
---
---     trigger zone / { point, radius }   -> Circle on that centre + radius
---     unit name / Unit                   -> Circle on the unit, radius 2222 m,
---                                           and (with `draw`) a follow loop
---     group name / Group                 -> Multy on the group's ME route
---     airbase name / Airbase             -> Circle on the field, or its runway
---                                           hull with enum = Multy
---     Spline / array of points           -> Multy on that ring
---
---`draw` is a marker id (Utils.Markers.Get_new()); passing one draws the shape
---for every coalition in transparent black, i.e. fill-only, like the OG.
---
---Nothing usable in `Zone` logs "[TGFB : Poly] ERROR found in creating poly
---for ..." and hands back a zone that answers nothing.
---@param Zone TGFB.Poly.ZoneLike
---@param draw? number     marker id to draw with
---@param enum? TGFB.Poly.type   airbases only: Multy = runway hull, else circle
---@param Radius? number   overrides the radius the source would have given
---@return TGFB.Poly
function Poly_manager:New(Zone, draw, enum, Radius) end

---Puts this table back at its OG place: the global `Poly_manager`.
---
---     local Poly_manager = require("tgfb.poly").setup()
---@return TGFB.PolyLib self
function Poly_manager.setup() end

--#endregion

return Poly_manager
