---@meta tgfb.spline
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- require("tgfb.spline")  ->  the Spline usertype table.
--
-- Source of truth: src/Modules/Spline/spawn.cpp (luaopen_tgfb_spline) and
-- src/Modules/Spline/include/Spline.hpp.
--
-- The returned table IS the metatable of every Spline instance.
-- Also reachable as Utils.Math.Spline and TGFB.Spline.
--
--     local Spline = require("tgfb.spline")
--     local poly   = Spline{ p1, p2, p3 }
--
-- Points come back as Vec userdata, so require("tgfb.vector") in the same
-- state first (require("tgfb.Utils") and require("tgfb") both do it for you).
--
-- MUTATION: unlike Vec, several operators and methods MUTATE self and hand the
-- SAME userdata back so calls chain. Each one is marked below -- this is an OG
-- quirk kept on purpose, do not assume a copy.
--
-- Read-only methods also accept a plain array-of-points table in place of a
-- Spline userdata for `self`; the mutating ones need the real userdata.
-- ---------------------------------------------------------------------------

---Anything that can stand in for a Spline: a Spline userdata, an array of
---points, or a single point.
---@alias TGFB.SplineLike TGFB.Spline|TGFB.VecLike[]|TGFB.VecLike

--#region instance

---An ordered list of points. Indices on the Lua side are 1-BASED
---(`s[1]` is the first point); the C++ core is 0-based and the binding shifts.
---@class TGFB.Spline
---@operator add(TGFB.VecLike|TGFB.Spline): TGFB.Spline
---@operator sub(number|TGFB.VecLike|TGFB.Spline): TGFB.Spline
---@operator unm: TGFB.Spline
---@operator mul(number): TGFB.Spline
---@operator div(number): TGFB.Spline
---@operator mod(number|TGFB.Spline): number
---@operator concat(TGFB.Spline): TGFB.Spline
---@operator len: integer
local Spline = {}

-- Metamethods in full:
--   #s            point count
--   -s            reversed COPY
--   s + vec       insert the point           (MUTATES s, returns s)
--   s + other     joined copy (falls into __concat)
--   s - n         remove n points from the end   (MUTATES s)
--   s - vec       remove the first match         (MUTATES s)
--   s - other     remove every shared point      (MUTATES s)
--   s * n         n >= 1 -> Catmull-Rom with floor(n) segments; 0 < n < 1 -> thinned copy
--   s / n         copy thinned by ratio 1/n
--   s % n         #s % n         (floored modulo, like Lua's %)
--   s % other     #s % #other
--   s .. other    joined copy
--   s == other    pointwise equality
--   s[i]          Get_point(i)   (1-based, logs a fallback warning)
--   s[i] = vec    set(vec, i)    (1-based, logs a warning)
--   tostring(s)   "{\nvec(...)\n...\n}"

--#region getters

---Every point as a plain array of Vec.
---@return TGFB.Vec[]
function Spline:get() end

---Every point as a plain {x, y, z} table (land height filled in).
---@return vec3[]
function Spline:get_vec3() end

---Every point as a plain {x, y} table.
---@return vec2[]
function Spline:get_vec2() end

---One point. 1-BASED. Defaults to the LAST point; out of range yields an
---empty Vec rather than nil.
---@param idx? integer
---@return TGFB.Vec
function Spline:Get_point(idx) end

--#endregion

--#region editing

---A new, independent spline. Take one before any of the MUTATING calls below
---if you need the original to survive them.
---@return TGFB.Spline  a new, independent spline
function Spline:copy() end

---Insert a point. MUTATES and returns self.
---@param v TGFB.VecLike
---@param idx? integer  1-based; default appends
---@return TGFB.Spline self
function Spline:insert(v, idx) end

---Overwrite the point at `idx` (1-based). MUTATES.
---@param v TGFB.VecLike
---@param idx integer
function Spline:set(v, idx) end

---Remove points. MUTATES and returns self.
---`what` as a number removes that many points starting at `idx` (default: the
---end); `what` as a point removes the first matching point.
---@param what number|TGFB.VecLike
---@param idx? integer  1-based, only used with a numeric `what`
---@return TGFB.Spline self
function Spline:remove(what, idx) end

---First point == last point.
---@return boolean
function Spline:Is_closed_loop() end

---Promote every point to 3D (land height sampled). MUTATES, returns self.
---@return TGFB.Spline self
function Spline:Make_vec3() end

---Flatten every point to 2D. MUTATES, returns self.
---@return TGFB.Spline self
function Spline:Make_vec2() end

--#endregion

--#region queries

---Component average of every point.
---@return TGFB.Vec
function Spline:Get_avr_point() end

---Nearest point of the spline to `v`.
---@param v TGFB.VecLike
---@return TGFB.Vec
function Spline:Get_Closed_point(v) end

---First segment hit by the ray. nil when nothing is hit.
---@param origin TGFB.VecLike
---@param dir TGFB.VecLike
---@return TGFB.Vec|nil
function Spline:IntersectRay(origin, dir) end

---Signed shoelace area in m^2 (+ counter-clockwise), wrapping last -> first.
---@return number
function Spline:area() end

---Area-weighted polygon centroid, land-height sampled.
---@return TGFB.Vec
function Spline:centroid() end

---Which side of the NEAREST segment `v` sits on: +1 left of travel, -1 right,
---0 on the line.
---@param v TGFB.VecLike
---@return number
function Spline:side_of(v) end

---Perpendicular distance in metres to the nearest segment, signed like
---side_of.
---@param v TGFB.VecLike
---@return number
function Spline:signed_distance(v) end

---Axis-aligned bounding box.
---@return { min: TGFB.Vec, max: TGFB.Vec }
function Spline:bbox() end

---Point-in-polygon (crossing number).
---@param v TGFB.VecLike
---@return boolean
function Spline:In_Spline(v) end

--#endregion

--#region curve math

---Catmull-Rom smoothing: rounds the corners off a hard-angled route while
---still passing THROUGH every original point -- the go-to for turning Mission
---Editor waypoints into a flyable-looking curve. Under 4 points there is
---nothing to curve and you get an untouched copy back; otherwise the source is
---resampled to even spacing first, and both endpoints survive.
---@param segments? integer  points generated per original leg, default 10 -- higher is smoother and heavier
---@param exaggeration? number  multiplier on the curvature terms, default 1 (standard Catmull-Rom). Above 1 the curve overshoots the corners harder.
---@return TGFB.Spline
function Spline:Spline_catmull(segments, exaggeration) end

---NURBS resampling: the points become CONTROL points that pull the curve
---toward them rather than sitting on it, so the result is smoother -- and
---looser -- than Spline_catmull, which passes through every point.
---
---Runs resample_uniform() first, so spacing is even going in. Fewer control
---points than `degree + 1` and it gives up, returning a plain 3D copy.
---@param weights number|number[]|nil  pull strength: one number for every interior point, or one per point. Endpoints are always pinned at 1. nil -> all 1 (a plain B-spline).
---@param resolution? number  points to generate, default 4x the control count
---@param degree? integer  curve order, default 3 (cubic); higher = smoother and looser
---@param knot_vector? number[]  advanced: the parameter spacing. Default is a clamped uniform vector, which is what pins the curve to its two endpoints.
---@return TGFB.Spline
function Spline:Spline_NURBS(weights, resolution, degree, knot_vector) end

---Keep `ratio` (0..1] of the points, endpoints always kept.
---OG quirk: the keep path returns a NEW spline and leaves self alone; only the
---ratio <= 0 collapse path mutates.
---@param ratio number
---@return TGFB.Spline
function Spline:thin(ratio) end

---New spline with points spaced `dist` metres apart along arc length.
---@param dist? number
---@return TGFB.Spline
function Spline:resample_uniform(dist) end

---Morph toward `other` by t (0 = self, 1 = other): both are resampled to equal
---point counts along arc length, then lerped. The frontline advance/retreat
---tween.
---@param other TGFB.SplineLike
---@param t number
---@return TGFB.Spline
function Spline:blend(other, t) end

---Douglas-Peucker simplification. Keeps the ORIGINAL points (so heights
---survive) and both endpoints.
---@param eps? number  metres; nil or <= 0 -> auto (0.5% of the bbox diagonal)
---@return TGFB.Spline
function Spline:simplify(eps) end

---Chaikin corner cutting. Open lines pin both endpoints, closed loops cut
---around the seam.
---@param iters? integer  default 2
---@return TGFB.Spline
function Spline:smooth_chaikin(iters) end

---Clipper2 boolean: this polygon MINUS other (both treated as closed rings).
---Keeps the largest resulting outline by |area|. Empty when other covers this.
---@param other TGFB.SplineLike
---@return TGFB.Spline
function Spline:difference(other) end

--#endregion

--#region expansion

---Options accepted by Expand_line_Skeleton / Offset_Frontline_Async.
---@class TGFB.Spline.ExpandOpts
---@field join? "round"|"miter"|"square"|"bevel"  default "round"
---@field miter_limit? number   default 2.0, only used by "miter"
---@field precision? integer    decimal digits kept during int64 snapping, default 2
---@field arc_tolerance? number default 0 (Clipper2 auto), only used by "round"

---OG timer-batched expander, ported SYNCHRONOUSLY: `Execute_f` fires before
---this call returns. MUTATES and returns self.
---
---Pass nil for any argument you want defaulted -- every parameter consumes
---exactly one slot, so a nil hole cannot shift the ones after it.
---@param interpolation_f fun(s: TGFB.Spline): TGFB.Spline|nil  optional final smoothing pass
---@param offset number|nil
---@param miter_limit number|nil
---@param round_segments integer|nil
---@param Execute_f fun(s: TGFB.Spline)|nil
---@return TGFB.Spline self
function Spline:Expand_line_Async(interpolation_f, offset, miter_limit, round_segments, Execute_f) end

---Offset the frontline by `distance`. Synchronous, `Execute_f` fires before
---the call returns. MUTATES and returns self.
---@param distance number|nil
---@param opts TGFB.Spline.ExpandOpts|nil
---@param Execute_f fun(s: TGFB.Spline)|nil
---@return TGFB.Spline self
function Spline:Offset_Frontline_Async(distance, opts, Execute_f) end

---Clipper2 skeleton-style expansion. Plain synchronous function: it RETURNS
---the new outline and never touches self. An open line becomes a closed
---outline around the source ("sausage"); a closed loop grows (positive
---distance) or shrinks (negative).
---@param distance? number  metres
---@param opts? TGFB.Spline.ExpandOpts
---@param Execute_f? fun(s: TGFB.Spline)  handed its own copy of the result
---@return TGFB.Spline
function Spline:Expand_line_Skeleton(distance, opts, Execute_f) end

--#endregion

--#region random sampling

---Uniform random point inside the polygon, land-height sampled.
---@param seed? number  reproducible draw
---@return TGFB.Vec
function Spline:random_point_in(seed) end

---Uniform random point along the arc length.
---@param seed? number
---@return TGFB.Vec
function Spline:random_point_on(seed) end

---Bridson Poisson-disk samples inside the polygon, at least `spacing` apart.
---@param spacing? number   nil or <= 0 -> 5% of the bbox diagonal
---@param k? integer        candidate attempts per active point, default 30
---@param seed? number
---@return TGFB.Spline  the accepted points
function Spline:poisson_sample(spacing, k, seed) end

--#endregion

--#region transformations

---Add `v` to every point. MUTATES, returns self.
---@param v TGFB.VecLike
---@return TGFB.Spline self
function Spline:move(v) end

---Multiply every point by `s`. MUTATES, returns self.
---@param s number
---@return TGFB.Spline self
function Spline:scale(s) end

---Extend every point along `scaler` by `distance`. MUTATES, returns self.
---@param scaler TGFB.VecLike
---@param distance number
---@return TGFB.Spline self
function Spline:Extend_Spline(scaler, distance) end

--#endregion

--#region drawing (bounces into Utils.Markers)

---Draw the spline as a filled polygon on the F10 map. Returns nothing.
---@param Mk_id integer                 marker id, from Utils.Markers.Get_new()
---@param coal coalition.side
---@param color number[]                {r, g, b, a}, each 0..1
---@param colorfill number[]            {r, g, b, a}, each 0..1
---@param linenbr TGFB.LineType
function Spline:Draw_poly(Mk_id, coal, color, colorfill, linenbr) end

---Draw the spline as connected line segments.
---@param coal coalition.side
---@param color number[]      {r, g, b, a}
---@param linenbr TGFB.LineType
---@return integer[] mk_ids  the marker ids used
function Spline:Draw_line(coal, color, linenbr) end

--#endregion
--#endregion

--#region statics

---Normalise any spline-like value into a real Spline userdata carrying the
---module env. The funnel every read-only method uses internally.
---@param v TGFB.SplineLike|nil
---@return TGFB.Spline
function Spline.from(v) end

--#endregion

---The module table: callable, and the metatable of every instance.
---@class TGFB.SplineLib : TGFB.Spline
---@overload fun(): TGFB.Spline
---@overload fun(points: TGFB.VecLike[]): TGFB.Spline
---@overload fun(single: TGFB.VecLike|TGFB.Spline): TGFB.Spline
---@overload fun(...: TGFB.VecLike): TGFB.Spline
local SplineLib = Spline

---Puts this table back at its OG place: `Utils.Math.Spline`.
---
---Same story as the Vector module -- the OG file read
---`Utils.Math.Spline or {}` and wrote itself back there; there was never a
---`Spline` global.
---
---     local Spline = require("tgfb.spline").setup()
---@return TGFB.SplineLib self
function SplineLib.setup() end

return SplineLib
