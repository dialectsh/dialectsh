-- SPDX-License-Identifier: MIT
local fs = require("dfs")
local M = {}

function M.modules(P, parent, add)
  local function include(name)
    if type(name) == "string" and name:sub(1, #parent) == parent then
      add(name:match("^[%w_]+", #parent + 1))
    end
  end
  for name in P.iter(P.modules) do include(name) end
  for name in pairs(R.need("python/frozen").modules) do include(name) end
  local subdir = "/" .. parent:gsub("%.", "/")
  local root = (DSH_LIB or ".") .. "/rt/python/"
  for _, dir in ipairs({"mod", "ext"}) do
    for _, file in ipairs(vp.liblist(root .. dir .. subdir) or {}) do
      add(file:match("^([%w_]+)%.lua$"))
    end
  end
  local function scan(dir)
    local path = (dir == "" and "." or dir) .. subdir
    for _, row in ipairs(fs.readdir(path) or {}) do
      local name = row[1]:match("^([%w_]+)%.py$")
      if name and name ~= "__init__" then
        add(name)
      elseif row[1]:match("^[%w_]+$") and vp.stat(path .. row[1] .. "/__init__.py") then
        add(row[1])
      end
    end
  end
  local paths = P.lookup(P.sys, "path")
  if P.kind(paths) == "list" then
    for _, dir in ipairs(paths.data) do
      if type(dir) == "string" then scan(dir) end
    end
  end
end

-- Only inspect stored attributes. Never evaluate expressions or call __dir__ in raw mode.
local function stored_parent(P, globals, builtins, parent)
  local obj
  for key in parent:gmatch("[%w_\128-\255]+") do
    if obj == nil then
      obj = P.read_name(globals, key)
      if obj == nil then obj = P.read_name(builtins, key) end
    elseif P.kind(obj) == "instance" and obj.attributes then
      obj = P.read_attribute(obj, key)
    else
      return
    end
    if obj == nil then return end
  end
  return obj
end

function M.new(P, globals)
  local builtins = P.default_builtins()
  local keywords = {}
  R.need("python/mod/keyword").init(P, keywords)
  return function(buf, cur)
    local line = buf:sub(1, cur - 1):match("[^\n;]*$")
    local word = line:match("[%w_%.\128-\255]*$")
    local before = line:sub(1, #line - #word)
    local prefix = word:match("[%w_\128-\255]*$")
    local parent = word:sub(1, #word - #prefix)
    local items, seen = {}, {}
    local function add(name)
      if type(name) == "string" and name:match("^[%a_\128-\255][%w_\128-\255]*$") and
          name:sub(1, #prefix) == prefix and not seen[name] then
        seen[name] = true
        items[#items + 1] = {text = name}
      end
    end
    local function names(mapping)
      for name in P.iter(mapping) do add(name) end
    end
    local from = before:match("^%s*from%s+([%w_%.]+)%s+import%s+$")
    if from then
      local mod = P.lookup(P.modules, from)
      if mod then names(P.directory(mod)) end
      M.modules(P, from .. ".", add)
    elseif before:match("^%s*import%s+") or before:match("^%s*from%s+$") then
      M.modules(P, parent, add)
    elseif parent ~= "" then
      local obj = stored_parent(P, globals, builtins, parent)
      if obj ~= nil then names(P.directory(obj)) end
    else
      names(globals)
      names(builtins)
      names(keywords.kwlist)
      names(keywords.softkwlist)
    end
    table.sort(items, function(a, b) return a.text < b.text end)
    return {items = items, first = cur - #prefix, last = cur - 1}
  end
end
return M
