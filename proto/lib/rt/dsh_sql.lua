-- SPDX-License-Identifier: MIT
-- tools of dsh `sql { }` blocks at the prompt: completion of the default database's tables and columns. MIT
-- The block itself runs through __d.sql (lib/rt/dsh.lua); this half is only for the editor.
local M = {}
function M.new(d, E, DM, S)
  local o = {}
  function o.sample() return DM.newlist() end    -- a sql expression is a list of rows
  function o.complete(inner)                      -- inner: the block's text up to the cursor
    local p = inner:match("[%a_][%w_]*$") or ""
    local before = inner:sub(1, #inner - #p)
    if select(2, before:gsub("'", "")) % 2 == 1 or before:find("%-%-[^\n]*$") or before:find("%$$") then return nil end   -- in a string, a comment, or a $name
    local items = {}
    local ok, rows = pcall(d.sql, nil, 1, "select name from sqlite_master where type in ('table', 'view') order by name")
    if not ok then return items, p end
    for i = 1, rows.n do local t = rows[i].v.name items[#items + 1] = {text = t, desc = "table"}
      if t:find("^[%w_]+$") then local ok2, cols = pcall(d.sql, nil, 1, "pragma table_info(" .. t .. ")")
        if ok2 then for j = 1, cols.n do items[#items + 1] = {text = cols[j].v.name, desc = "column of " .. t} end end end end
    for w in ("select from where group by order having limit insert into values update set delete create table join on as and or not null"):gmatch("%S+") do items[#items + 1] = {text = w, desc = "SQL"} end
    return items, p end
  return o end
return M
