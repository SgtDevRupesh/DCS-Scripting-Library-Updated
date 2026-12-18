---@meta tgfb.utils
---@diagnostic disable
-- ---------------------------------------------------------------------------
-- require("tgfb.utils")  ->  the same toolbox as require("tgfb.Utils").
--
-- Both spellings are real exports (luaopen_tgfb_Utils and the forwarding
-- luaopen_tgfb_utils, both in src/Modules/Tools/spawn_tools.cpp) and both hand
-- back the SAME registry-pinned table -- a mission that used one, then the
-- other, still only ever sees one toolbox.
--
-- The whole API lives in API/utils.lua; this file only teaches the language
-- server the second name.
-- ---------------------------------------------------------------------------

---@type TGFB.Utils
local Utils

return Utils
