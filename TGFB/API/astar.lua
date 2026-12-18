---@meta tgfb.astar
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- require("tgfb.astar")  ->  the A_star usertype table.
--
-- Source of truth: src/Modules/AStar/spawn.cpp (luaopen_tgfb_astar) and
-- src/Modules/AStar/include/AStar.hpp.
--
-- The returned table IS the metatable of every A_star instance. Also reachable
-- as TGFB.AStar, and as TGFB.Front_line.A_star after setup().
--
--     local A_star = require("tgfb.astar").setup()
--
--     local map  = A_star.MAP_class(375, { x = corridor_length, y = corridor_width })
--     local algo = A_star:new(map, Start_pos, End_pos)
--
--     algo:Setup_map()                       -- samples terrain into the grid
--     for x = 1, map.Max.x do                -- your own cost pass
--         for y = 1, map.Max.y do
--             algo:Set_cost(x, y, Do_cost_calc(x, y))
--         end
--     end
--
--     local path = algo:ComputePath()        -- grid cells, or nil
--     local line = algo:Path_to_world(path)  -- those cells as Vecs
--
-- The grid is NOT world-axis aligned: it is laid along the START -> END line.
-- x runs from START (1) to END (Max.x); y runs across it, Max.y / 2 being the
-- centre line, one cell every `map_pixel` metres.
--
-- ---------------------------------------------------------------------------
-- PORTED FROM "Scripts/Front_line/2) A_star.lua" -- two behaviour changes
-- ---------------------------------------------------------------------------
--  1. NO TIMERS, NO CALLBACKS. The OG spread Setup_map over ~1700 cells per
--     second of model time and stepped ComputePath one node per tick, both to
--     keep the DCS Lua state alive. Native code needs neither: both run to
--     completion in the call and RETURN. Whatever ran inside the OG's
--     On_Complete goes after the call now.
--
--  2. THE GRIDS ARE NOT TABLES OF TABLES. `MAP.Height[x][y]` is
--     `map:Height(x, y)`, and the same for Buildings / Surface; the cost map is
--     `algo:Get_cost(x, y)` / `algo:Set_cost(x, y, v)` rather than an assignment
--     to `algo.Cost`. Out-of-range reads answer nil, like indexing a row the OG
--     never built.
--
--  3. THE DIRECTION SHUFFLE ACTUALLY SHUFFLES. The OG shuffled through a helper
--     that copies with `ipairs`, and `Dirs` is keyed by heading -- so it handed
--     back an EMPTY list, and on the ~89% of pops that rolled true the search
--     expanded no neighbours at all and left that cell closed for good. Paths
--     from this port will not match the OG's node for node.
--
-- What did NOT change: the heap's pop order, the diagonal sqrt(2) step scaling,
-- the heuristic re-sampling terrain through Get_map_coord, and the Dirs key
-- names.
-- ---------------------------------------------------------------------------

--#region shapes

---One grid cell. NOT a world position -- run it through `Get_map_coord` or
---`Path_to_world` for that.
---@class TGFB.AStar.Cell
---@field x integer  1 .. MAP.Max.x, along the START -> END line
---@field y integer  1 .. MAP.Max.y, across it

---One of the 8 neighbour offsets.
---@class TGFB.AStar.Direction
---@field dx integer
---@field dy integer

---Grid size in CELLS. Derived from `Dimensions / map_pixel`; read-only.
---@class TGFB.AStar.Max
---@field x integer
---@field y integer

---The two unit vectors the grid is built on, taken from START -> END.
---@class TGFB.AStar.Extra
---@field gridDir TGFB.Vec   normalised START -> END
---@field gridPerp TGFB.Vec  perpendicular to it

--#endregion

--#region MAP

---The search grid: how big a cell is, how big the corridor is, and the three
---per-cell samples `Setup_map` fills in.
---
---OG: the `TGFB_FrontLine.MAP` table Core.lua built inline.
---@class TGFB.AStar.MAP
---@field map_pixel number      how big each cell is, in metres
---@field Dimensions TGFB.Vec   corridor size in METRES -- x along the line, y across it
---@field Max TGFB.AStar.Max    the same thing in cells (read-only)
local MAP = {}

---Re-derive `Max` from `Dimensions` / `map_pixel` and re-size the three grids.
---
---CLEARS them. Called for you by `A_star:new`, so you only need it after
---changing `map_pixel` or `Dimensions` by hand.
function MAP:Resize() end

---Is there a grid to search at all (`Max` bigger than 1x1)?
---@return boolean
function MAP:Ready() end

---How many objects `Setup_map` found within `map_pixel` of the cell -- units,
---scenery and airbases together.
---@param x integer
---@param y integer
---@return integer|nil  nil when out of range
function MAP:Buildings(x, y) end

---Terrain height (MSL) at the cell centre.
---@param x integer
---@param y integer
---@return number|nil  nil when out of range
function MAP:Height(x, y) end

---Surface type at the cell centre.
---@param x integer
---@param y integer
---@return land.SurfaceType|nil  nil when out of range
function MAP:Surface(x, y) end

---The OG's debug spelling of a surface: "Land", "Road", "RUNWAY",
---"Water (Shallow)", "Water (deep)".
---@param x integer
---@param y integer
---@return string|nil  nil when out of range
function MAP:Surface_text(x, y) end

---@param x integer
---@param y integer
---@param value integer
---@return boolean written  false when out of range
function MAP:Set_Buildings(x, y, value) end

---@param x integer
---@param y integer
---@param value number
---@return boolean written  false when out of range
function MAP:Set_Height(x, y, value) end

---@param x integer
---@param y integer
---@param value land.SurfaceType
---@return boolean written  false when out of range
function MAP:Set_Surface(x, y, value) end

---The MAP class table, and the metatable of every MAP instance. Reached as
---`A_star.MAP_class` -- NOT `A_star.MAP`, which is an instance's own grid.
---@class TGFB.AStar.MAPLib : TGFB.AStar.MAP
---@overload fun(map_pixel: number, dimensions: TGFB.VecLike): TGFB.AStar.MAP
---@overload fun(map_pixel: number, length: number, width: number): TGFB.AStar.MAP
---@overload fun(): TGFB.AStar.MAP
local MAP_class = MAP

--#endregion

--#region A_star

---One search: a grid, the two ends of the corridor, and a cost map over it.
---@class TGFB.AStar
---@field MAP TGFB.AStar.MAP            the grid this search runs on
---@field START TGFB.Vec                where the corridor begins (read-only)
---@field END TGFB.Vec                  where it ends (read-only)
---@field MAP_Extra TGFB.AStar.Extra    the grid's two axes (read-only)
local A_star = {}

---Which cell a world position falls in, clamped into the grid.
---
---Two returns, like the OG -- not a Cell.
---@param pos TGFB.VecLike
---@return integer x
---@return integer y
function A_star:pos_to_cell(pos) end

---Where a cell sits in the world, with y corrected to terrain height.
---
---Takes NUMBERS, not integers: the OG calls it with `Max.y / 2` and with 0 to
---draw the corridor's corners, both of which are off-grid on purpose.
---@param x number
---@param y number
---@return TGFB.Vec
function A_star:Get_map_coord(x, y) end

---Sample the terrain into `MAP.Buildings` / `.Height` / `.Surface`, one cell at
---a time, over the whole grid.
---
---This is the expensive call -- three DCS queries per cell, and a corridor is
---easily 200,000 cells. It RETURNS when the map is built (the OG spread it over
---timer ticks and never told you when it was done).
function A_star:Setup_map() end

---Run the search.
---
---Needs a cost for every cell first: an uncosted neighbour is skipped with a
---"NIL cost" warning, exactly as the OG did, so an empty cost map finds nothing.
---
---START and END being the same point yields the single cell they resolve to.
---@return TGFB.AStar.Cell[]|nil  START -> END, or nil when there is no path
function A_star:ComputePath() end

---Every cell of a path as a world position (`Get_map_coord` over the list).
---
---Not in the OG -- every caller was writing this loop.
---@param path TGFB.AStar.Cell[]
---@return TGFB.Vec[]
function A_star:Path_to_world(path) end

---What it costs to step into this cell. Diagonal moves scale by sqrt(2) inside
---the search; do not pre-scale here.
---@param x integer
---@param y integer
---@param value number
---@return boolean written  false when out of range
function A_star:Set_cost(x, y, value) end

---The whole cost map at once, in the OG's `Cost[x][y]` shape -- what
---Core.lua's `A_STAR_algo.Cost = self.A_star_Cost_map` assigned.
---
---Cells the table does not carry are left as they were.
---@param cost table<integer, table<integer, number>>
---@return integer written  how many cells were taken
function A_star:Set_cost_map(cost) end

---@param x integer
---@param y integer
---@return number|nil  nil when out of range, or when nothing costed that cell
function A_star:Get_cost(x, y) end

---Drop every cost back to "uncosted".
function A_star:Clear_cost() end

---How many nodes are on the open heap right now.
---@return integer
function A_star:heap_size() end

---@return boolean
function A_star:heap_is_empty() end

---Empty the open heap. `ComputePath` does this for you on entry.
function A_star:heap_clear() end

--#endregion

--#region module

---The 8 neighbour offsets, KEYED BY HEADING. The key names are interface, not
---decoration: Core.lua finds a heading by matching dx/dy and then uses the key
---it landed on.
---@alias TGFB.AStar.Dirs
---| '"E | Right"'
---| '"W | Left"'
---| '"N | Top"'
---| '"S | Bodem"'
---| '"NE | Top-Right"'
---| '"NW | Top-Left"'
---| '"SE | Bodem-Right"'
---| '"SW | Bodem-Left"'

---The module table, and the metatable of every A_star instance.
---@class TGFB.AStarLib : TGFB.AStar
---@field MAP_class TGFB.AStar.MAPLib
---@field Dirs table<TGFB.AStar.Dirs, TGFB.AStar.Direction>
local A_star_lib = A_star

---Build a search.
---
---`MAP` takes a MAP instance, or a `{ map_pixel = , Dimensions = }` table to
---build one from; anything else gets an empty grid, which searches nothing.
---The MAP is RESIZED here -- `Max` is derived from it and the three grids are
---cleared, which is what the OG's `A_star:new` did when it wrote `MAP.Max`.
---@param MAP TGFB.AStar.MAP|{ map_pixel: number, Dimensions: TGFB.VecLike }
---@param Start TGFB.VecLike
---@param End TGFB.VecLike
---@return TGFB.AStar
function A_star_lib:new(MAP, Start, End) end

---Puts both classes back where "1) Init.lua" declared them:
---
---     TGFB.Front_line.A_star   this table
---     TGFB.Front_line.MAP      the MAP class
---
---     local A_star = require("tgfb.astar").setup()
---@return TGFB.AStarLib self
function A_star_lib.setup() end

--#endregion

return A_star_lib
