---@meta tgfb.vector
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- require("tgfb.vector")  ->  the Vec usertype table.
--
-- Source of truth: src/Modules/Vector/spawn.cpp (luaopen_tgfb_vector) and
-- src/Modules/Vector/include/Vec.hpp.
--
-- The returned table IS the metatable of every Vec instance, so statics and
-- methods share one table and getmetatable(v) == require("tgfb.vector").
-- Also reachable as Utils.Math.Vector and TGFB.Vector.
--
--     local Vec = require("tgfb.vector")
--     local p   = Vec(1000, 50, 2000)
--
-- Every Vec is IMMUTABLE: no method mutates self, they all return a new Vec.
-- Every method also accepts a plain {x=,y=,z=} / {1,2,3} table in place of a
-- Vec userdata (raw DCS points work everywhere), self included -- as well as a
-- live DCS object, which is asked for its point:
--
--     local d = Vec.Get_Distance(Unit.getByName("Uzi 1-1"), zone_centre)
-- ---------------------------------------------------------------------------

---Anything that can stand in for a Vec: a Vec userdata, a DCS point table, a
---positional {x, y, z} array, or a live DCS object -- an Object (Unit, Weapon,
---StaticObject, SceneryObject, Airbase) resolves through its own getPoint(),
---a Group through the average point of its units.
---@alias TGFB.VecLike TGFB.Vec|vec2|vec3|number[]|Object|Group

--#region instance

---An immutable 2D/3D vector. `z` is nil for a 2D vec -- that is what Is_3D()
---tests, and several methods branch on it.
---@class TGFB.Vec
---@field x number   north/south
---@field y number   east/west when 2D, altitude when 3D
---@field z number|nil  east/west when 3D, nil when 2D
---@operator add(TGFB.VecLike): TGFB.Vec
---@operator sub(TGFB.VecLike): TGFB.Vec
---@operator unm: TGFB.Vec
---@operator mul(number): TGFB.Vec
---@operator div(number): TGFB.Vec
---@operator len: number
local Vec = {}

-- Comparison metamethods (not expressible as @operator):
--   v == other   componentwise equality (missing z reads as 0)
--   #v           length
--   v * other    Vec * number -> Vec ; Vec * Vec -> number (dot product)
--   v <= other   ALL components satisfy <=   (vec/number on either side)
--   v <  other   ANY component satisfies <   (vec/number on either side)
--   tostring(v)  "vec(x, y, z)" / "vec(x, y)", 3 decimals

---An independent duplicate. Vecs never mutate, so you rarely need one -- it is
---here for symmetry with the rest of the API.
---@return TGFB.Vec
function Vec:copy() end

---True when this vec carries a z component, i.e. it is a 3D point rather than
---a flat ground position.
---@return boolean
function Vec:Is_3D() end

---Euclidean length -- for a position, its distance from the map origin; for a
---direction or velocity, its magnitude. Same as `#v`.
---@return number
function Vec:len() end

---True when every component is (near enough) zero. Worth testing before
---normalize(), which has no direction to hand back for a zero vector.
---@param eps? number  tolerance, defaults to an exact zero test
---@return boolean
function Vec:isZero(eps) end

---Distance between two points. Works as a method (`a:Get_Distance(b)`) and as
---a static (`Vec.Get_Distance(a, b)`).
---@param other TGFB.VecLike
---@return number
function Vec:Get_Distance(other) end

--#endregion

--#region calculations

---Dot product -- `|a| * |b| * cos(angle)`. Positive when the two point the same
---way, zero when they are perpendicular, negative when opposed, so it is the
---cheap "is this thing in front of me?" test. Same as `a * b`.
---@param other TGFB.VecLike
---@return number
function Vec:dot(other) end

---Cross product -- a vector perpendicular to both, whose length is the area of
---the parallelogram they span. The usual way to get a surface normal or a
---turn direction.
---@param other TGFB.VecLike
---@return TGFB.Vec
function Vec:cross(other) end

---Unit vector in the same direction: the direction with the distance thrown
---away, length 1. What you feed anything that wants a heading.
---@return TGFB.Vec
function Vec:normalize() end

---Linear interpolation self -> other by `t` (0 = self, 1 = other, 0.5 = the
---midpoint). Values outside [0, 1] extrapolate past the ends.
---@param other TGFB.VecLike
---@param t number
---@return TGFB.Vec
function Vec:lerp(other, t) end

---Projection of self onto `onto`: the shadow self casts on that direction --
---how far along it you actually are, as a vector.
---@param onto TGFB.VecLike
---@return TGFB.Vec
function Vec:project(onto) end

---Reflection of self about `normal`, i.e. self bounced off a surface with that
---normal -- mirror angle in, angle out.
---@param normal TGFB.VecLike
---@return TGFB.Vec
function Vec:reflect(normal) end

---Component-wise (Hadamard) product.
---@param other TGFB.VecLike
---@return TGFB.Vec
function Vec:Multiply_elemets(other) end

--#endregion

--#region directional

---Step `distance` metres from self along the direction `scalar`.
---@param scalar TGFB.VecLike  direction vector
---@param distance number      metres (negative steps backwards)
---@return TGFB.Vec
function Vec:Extend_vector(scalar, distance) end

---Rotate on the ground plane (around the altitude axis), about the map ORIGIN.
---To spin about something else, subtract that pivot, rotate, add it back.
---@param degree number
---@return TGFB.Vec
function Vec:Rotate(degree) end

---The angle between the two directions -- always the unsigned one, 0..pi
---(0..180 in degrees), so it never tells you which way to turn; use
---Get_Bearing for that. A zero-length vector on either side yields 0.
---@param other TGFB.VecLike
---@param as_degrees? boolean  default false -> radians
---@return number
function Vec:angle_between(other, as_degrees) end

---Vector from self to `p`. Alias of Scaler_from_point.
---@param p TGFB.VecLike
---@return TGFB.Vec
function Vec:vector_from_points(p) end

---Unit direction from self to `p`.
---@param p TGFB.VecLike
---@return TGFB.Vec
function Vec:Scaler_from_point(p) end

---Midpoint of self -> other plus the perpendicular direction at it.
---OG typo kept on purpose ("Perpencicular").
---@param other TGFB.VecLike
---@param invert? boolean  flip the perpendicular, default false
---@return TGFB.Vec midpoint
---@return TGFB.Vec perpendicular
function Vec:Perpencicular(other, invert) end

--#endregion

--#region conversions

---Drop the altitude: 3D (x, y, z) -> 2D (x, z).
---@return TGFB.Vec
function Vec:makeVec2() end

---Promote to 3D, sampling land height for the altitude when it is missing.
---@param altitude? number
---@return TGFB.Vec
function Vec:makeVec3(altitude) end

---Apply `func` to every component.
---@param func fun(axis: number): number
---@return TGFB.Vec
function Vec:F_map(func) end

---Re-sample the altitude off the terrain (promotes a 2D vec first).
---@param altitude? number
---@return TGFB.Vec
function Vec:Set_ALT(altitude) end

---Plain DCS table {x = , y = } (2D projection).
---@return vec2
function Vec:Give_vec2() end

---Plain DCS table {x = , y = , z = } (land height filled in when 2D).
---@return vec3
function Vec:Give_vec3() end

---Plain positional array {x, y, z}.
---@return number[]
function Vec:Give_as_number() end

--#endregion

--#region mission scripting

---Read self as a WIND / velocity vector.
---OG typo kept on purpose ("Get_Wether_info").
---@return number bearing_from  degrees the wind blows FROM, [0, 360)
---@return number speed
function Vec:Get_Wether_info() end

---Attitude of `target` relative to self as a reference POINT.
---@param target Unit|Object  wrapped as a Unit, so anything with :getPosition()
---@return "hot"|"flanking"|"cold" attitude
---@return number angle  absolute angle in degrees
function Vec:Get_Attitude(target) end

--#endregion

--#region statics

---Bearing orig -> dest in degrees [0, 360) on the DCS ground plane.
---@param orig TGFB.VecLike
---@param dest TGFB.VecLike
---@return number
function Vec.Get_Bearing(orig, dest) end

---Component-wise maximum: each axis is the larger of the two. Together with
---MIN it is the corner pair of a bounding box.
---@param a TGFB.VecLike
---@param b TGFB.VecLike
---@return TGFB.Vec
function Vec.MAX(a, b) end

---Component-wise minimum: each axis is the smaller of the two.
---@param a TGFB.VecLike
---@param b TGFB.VecLike
---@return TGFB.Vec
function Vec.MIN(a, b) end

---Intersection of segment p1->p2 with segment p3->p4. nil when they miss.
---OG typo kept on purpose ("Intercect").
---@param p1 TGFB.VecLike
---@param p2 TGFB.VecLike
---@param p3 TGFB.VecLike
---@param p4 TGFB.VecLike
---@return TGFB.Vec|nil
function Vec.Intercect(p1, p2, p3, p4) end

---Intersection of ray (p1, direction d1) with ray (p2, direction d2).
---nil when they miss. OG typo kept on purpose.
---@param p1 TGFB.VecLike
---@param d1 TGFB.VecLike
---@param p2 TGFB.VecLike
---@param d2 TGFB.VecLike
---@return TGFB.Vec|nil
function Vec.Intercect_Scaler(p1, d1, p2, d2) end

---Unit vector pointing at `deg` (ground plane, 0 = north).
---@param deg number
---@return TGFB.Vec
function Vec.vector_from_degrees(deg) end

---Normalise any vec-like value into a real Vec userdata carrying the module
---env. This is the funnel every method uses internally.
---@param v TGFB.VecLike|number|nil
---@return TGFB.Vec
function Vec.from(v) end

--#endregion

---The module table: callable, and the metatable of every instance.
---@class TGFB.VecLib : TGFB.Vec
---@overload fun(): TGFB.Vec
---@overload fun(x: number, y?: number, z?: number): TGFB.Vec
---@overload fun(v: TGFB.VecLike): TGFB.Vec
local VecLib = Vec

---Puts this table back at its OG place: `Utils.Math.Vector`.
---
---reference/vec.lua never made a `Vec` global -- it read
---`Utils.Math.Vector or {}` and wrote itself back there. setup() does the same,
---creating the global `Utils` / `Utils.Math` if nothing has yet (require the
---toolbox and call ITS setup to fill them properly).
---
---     local Vec = require("tgfb.vector").setup()
---@return TGFB.VecLib self
function VecLib.setup() end

return VecLib
