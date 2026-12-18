# Annotation conventions — `reference/meta/`

These files are LuaLS / EmmyLua **annotation stubs**. They contain no runnable
code; `.luarc.json` puts `reference` on `workspace.library`, so the editor reads
them and nothing else does. Every file opens with `---@meta <module>` and
`---@diagnostic disable`, names its source of truth in C++, and groups its
surface with `--#region`.

`API/*.lua` describes what the DLL exports. `dcs.lua` describes the DCS
scripting engine — a curated core, not the full API.

The rule behind all of it: **the annotation must be true**. A stub that promises
a type the C++ does not return is worse than no stub, because the editor stops
warning about the mistake it should have caught.

---

## No bare `table`

A `table` in a `@param` / `@return` / `@field` checks nothing and completes
nothing. Write the class instead — and where the shape is real but had no name,
give it one:

| what it is | the class |
| ---------- | --------- |
| a group / static as the ME holds it | `TGFB.ME.Group.Aircraft`, `.Vehicle`, `TGFB.ME.Static`, `TGFB.ME.Unit.*` |
| a route and its points | `TGFB.ME.Route`, `TGFB.ME.Waypoint` (generated) |
| an action, built or still being built | `TGFB.Task.any` (generated) |
| an action as it sits in the mission table | `TGFB.Task.built` (generated) |
| the unit / payload databases | `TGFB.Unit_DB`, `TGFB.Payload_DB` (generated) |

A bare `table` is left only where the value genuinely is any table — the
`Utils.Table` helpers, a pass-through the DLL never reads (a ControlledTask
condition), or a field documented as dead OG bookkeeping.

## Generated files name no globals

`TGFB.Dump_DB(dir)` writes all three, and not one of them declares a global —
no `Utils`, no module path, not even in the prose (the tasking calls are
spelled `T.X`). Each hands its table back with a `return`, or declares types
alone:

| file | what it declares |
| ---- | ---------------- |
| `1) Unit_DB.lua` | `TGFB.Unit_DB`, over the dumped table itself |
| `2) Payload_DB.lua` | `TGFB.Payload_DB` the same way, plus `.Entry` / `.Counter` / `.Charge` / `.Info` / `.Prop` |
| `3) Tasking_DB.lua` | every tasking type, the OG surface included |

The two DB files are the **resolvers** for their types, which is why the class
sits on the data and not in a stub: `Unit_DB.ALL.plane` then completes the
airframes DCS actually shipped, where a `@field ALL table<string, table<string,
string>>` would have hidden every one of them behind a type. They also move
every patch — a module, a pylon, an added property — so a hand-written
restatement of them would be wrong by the next dump.

`API/utils.lua` is the file that says which table carries them:

```lua
---@field plane TGFB.Task.plane      -- utils.lua: the mount
---@class TGFB.Task.plane            -- Tasking_DB.lua: the shape
```

An action is a CONSTRUCTOR plus an OBJECT, and both halves are generated off
`Schema::Entry`. The constructor asks for the `required` fields alone — the ones
the C++ action class takes as constructor arguments — and the object it hands
back IS the params table, so it inherits the params class and adds the call:

```lua
---@class TGFB.Task.build.AttackGroup : Task_attackGroup_params
---@overload fun(): Task_attackGroup|nil, string|nil

---@alias TGFB.Task.fn.AttackGroup fun(groupId: Group|number|string): TGFB.Task.build.AttackGroup
```

`@class` + `@overload` is how a callable table is declared here (`rng`,
`Spline`, `Distance_Conversions` do the same). Nothing hand-written re-states
any of it: `API/utils.lua` names the mount and stops.

So the toolbox can be mounted anywhere — a different global, a local, a table
of your own — and the generated half still fits. Anything hand-written that
would hard-code `Utils.` in a TYPE belongs on the utils.lua side of that line.

Drop the dumped files anywhere under `reference/` (`.luarc.json` puts the whole
directory on `workspace.library`) and the editor picks them up.

---

## Enums are ASSIGNMENTS, never a bare local

LuaLS reads an `@enum` NAME as the enum's **value** type, not its table type. So
this completes nothing:

```lua
---@enum TGFB.Spawn.Skill
local Spawn_skill = { HIGH = 5 }   -- the local is never exported

---@class TGFB.Spawn.enum
---@field Skill TGFB.Spawn.Skill    -- ... so this is a NUMBER
```

`Utils.Spawn.enum.Skill` resolves to a number and `.HIGH` offers nothing —
you are back to writing `5`. Put the `@enum` on the assignment instead, which
is what the DCS Scripting Library does (`land.lua`, `AI.lua`) and what makes
the keys real:

```lua
---@class TGFB.Spawn.enum
local enum = {}

---@enum TGFB.Spawn.Skill
enum.Skill = { AVERAGE = 0, HIGH = 5 }
```

Nothing goes global for it — the mount is still a `@class`-annotated local. A
nested table (`enum.ROE.Air`, `enum.Layout.Ground`) is a plain `enum.X = {}`
with the enums assigned onto it, so the annotation matches the real shape.

## Where DCS has the enum, DCS's name wins

Several of ours mirror a table the mission scripting environment publishes —
`land.SurfaceType`, `Unit.Category`, `Group.Category`, `radio.modulation`,
`AI.Option.*.val.ROE`, `AI.Option.Ground.val.ALARM_STATE`, `AI.Option.id`,
`liquidType`, `Enum_BigSmokePreset` — key for key and value for value. Reach for
the DCS name in your own annotations. The mirror still exists (the DLL really
carries one, and it reads the same in the GUI and hooks states where the DCS
tables are absent), and a `*Like` union is what a parameter takes so either
spelling passes:

```lua
---@alias TGFB.Spawn.SurfaceLike TGFB.Spawn.SurfaceType|land.SurfaceType
```

Where DCS spells its own enum with STRINGS and the DLL uses numbers — `AI.Skill`
(`"Average"`), `AI.Task.VehicleFormation`, `Waypoint_type`, `Waypoint_action` —
the two are NOT interchangeable and only the union takes both. The C++
(`Skill_of`, `Formation_of` in `Spawn.cpp`) is what reads either.

---

## `---@generic` — the point

A generic ties one annotation to another so the editor can carry a *caller's*
type through a function it knows nothing about. Without it, everything the
function touches degrades to `any` and completion dies at the call site:

```lua
local list = { Unit.getByName("A"), Unit.getByName("B") }

local u = Utils.Table.Get_rand_key(list)   -- @return any  -> u:  (nothing)
local u = rng.Pick(list)                   -- @generic     -> u:Unit, full completion
```

Use one whenever a type **flows through** a function: in one side, out the
other, or in through a value and back out through a callback. Do not use one
where the type is already concrete — `Vec:normalize()` returns a `Vec`, and
writing that plainly is better than a generic that could only ever be `Vec`.

## The four patterns used here

**1. Container in, element out.** The container's `table<K, V>` is what makes
`K` and `V` inferable; a bare `table` erases both.

```lua
---@generic K, V
---@param tbl table<K, V>
---@return V|nil value
---@return K|nil key
function rng.Pick(tbl) end
```

**2. Identity / pass-through.** Same value back, possibly mutated. Constrain the
parameter when the function only accepts one kind of thing (`T: table`), leave
it unconstrained when it genuinely takes anything (`Table.copy` deep-copies a
table and hands a non-table straight back — so `T`, not `T: table`).

```lua
---@generic T: table
---@param tbl T
---@return T
function rng.Shuffle(tbl) end
```

**3. Value in, same value into a callback.** The DCS "pass a payload to the
handler" shape, and our menu commands.

```lua
---@generic A
---@param Func? fun(args: A)
---@param Args? A
function Menu:Add_Command(Name, Func, Args) end
```

**4. Element out of a rebuilt container.** The function returns a *new* table of
the same element type — say so with `V[]` rather than `table`.

```lua
---@generic V
---@param T1 table<any, V>
---@param T2 table<any, V>
---@return V[]
function Table.Join(T1, T2, copy_) end
```

## Naming

| letter | means |
| ------ | ----- |
| `T` | a whole value or table, handed back as it came in |
| `K`, `V` | a table's key and value type |
| `A` | a payload carried into a callback |
| `V` (alone) | an element type, when there is no key to name |

Single capitals, in that order, matching the surrounding files. Anything longer
reads like a class name in the hover text.

## Rules that bite

- `@generic` goes on the function's **own** doc block, above the `@param` lines
  that use it. It does not carry across functions or into a `@class`.
- A letter that appears only in `@return` and never in a `@param` can never be
  inferred — it resolves to `unknown`. Every generic needs an input.
- **Builder chains use `@return self`, not a generic** — where the call really
  does hand *itself* back. `self` follows the subclass at the call site, which
  is what `TGFB.Spawn.Master:Change_location` needs: the four spawn classes
  inherit it and each keeps its own type through the chain.
- **A control object hands back its OWNER, so it names that owner.** The spawn
  classes are a root plus a control per concern (`.Task`, `.Unit`, `.WP`, ...)
  and every control method returns the ROOT, not the control — so `@return self`
  there would be a lie (`self` is the control). `API/spawn.lua` writes the
  concrete class: `function AC_Task:Add_task(...)` is `@return TGFB.Spawn.Aircraft`.
  **A control that several classes share is still one class per owner**, never a
  union return. `.General_Settings` and `.Spawn_Settings` are bound once per
  owner in C++ (`Bind_general<AC>`, `Bind_general<GR>`, ...) and each metatable
  hands ITS class back, so the stub splits the same way: the readers stay on the
  shared `TGFB.Spawn.General` / `TGFB.Spawn.Settings` base, and every setter sits
  on `TGFB.Spawn.<class>.General_Settings` / `.Spawn_Settings` returning that one
  class. A `TGFB.Spawn.Aircraft|...Ground|...Ship|...Static` return would type a
  chain as all four at once and kill completion after the first setter.
- Inference reads left to right. When a callback parameter is declared before
  the value it receives, an inline function literal may be typed before its `A`
  is known — the annotation is still correct, the hover just fills in once the
  argument is written.
- Optional parameters keep `?` on the **parameter** (`@param seed? number`);
  nil-able **returns** are spelled as a union (`@return V|nil value`). Do not
  mix the two spellings.
- `@overload` is how a callable table or a multi-shape constructor is declared
  (`rng`, `Spline`, `Distance_Conversions`); a generic does not replace it.

## Where they are applied

| file | generics |
| ---- | -------- |
| `API/rng.lua` | `Pick` (K, V) and `Shuffle` (T: table), on the module and on `Generator` |
| `API/utils.lua` | `Table.copy`, `Get_rand_key`, `Insert_pos`, `Join`, `Find`, `Get_diff` |
| `API/player.lua` | `Menu:Add_Command` — the click payload |
| `dcs.lua` | `timer.scheduleFunction`, `world.searchObjects`, `missionCommands.addCommand` |

Everything else is concretely typed — `Vec`, `Spline`, `Poly_manager`, the
spawn classes and the player system all deal in named classes, where a generic
would add noise and buy nothing.
