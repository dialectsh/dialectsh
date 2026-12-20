-- SPDX-License-Identifier: MIT
-- jq command module search and lexical bindings. File access comes from the caller.
local J = R.need("jq_value")

local function linker(opts, globals)
  local cache = {}
  local function find(name, search, origin, data)
    if type(name) ~= "string" or name:find("%z") then J.cerr("Invalid module name") end
    local leaf = name:match("([^/]+)$")
    if not leaf or name:sub(1, 1) == "/" or ("/" .. name .. "/"):find("/../", 1, true) then
      J.cerr("Invalid module name: " .. name)
    end
    local suffix = data and ".json" or ".jq"
    local function try(dir)
      local base = dir .. "/" .. name
      for _, path in ipairs({ base .. suffix, base .. "/" .. leaf .. suffix }) do
        if cache[path] then return cache[path] end
        local text = opts.readfile(path)
        if text then
          local file = { dir = path:match("^(.*)/") }
          if data then
            file.values = J.newarr()
            for v in J.M.parse_json_stream(text) do file.values[#file.values + 1] = v end
          else
            file.defs, file.meta = J.parse_program(J.sanitize_utf8(text), true)
          end
          cache[path] = file
          return file
        end
      end
    end
    if type(search) == "string" then
      local file = try(search:sub(1, 1) == "/" and search or origin .. "/" .. search)
      if file then return file end
    end
    for _, dir in ipairs(opts.paths) do
      local file = try(dir)
      if file then return file end
    end
    J.cerr("module not found: " .. name)
  end

  local link
  local function exports(file, depth)
    if file.exports then return file.exports end
    if file.loading or depth > 100 then J.cerr("Circular or excessively deep module imports") end
    file.loading = true
    local env = link(file.meta, file.dir, depth)
    local funcs = {}
    for i, d in ipairs(file.defs) do
      local key = file.meta.v.defs[i]
      env = { parent = env, funcs = {} }
      funcs[key] = { params = d.params, body = d.body, env = env }
      env.funcs[key] = funcs[key]
    end
    file.exports = funcs
    return funcs
  end

  link = function(meta, origin, depth)
    local env = { parent = globals, funcs = {}, vars = {} }
    for _, dep in ipairs(meta.v.deps) do
      local d = dep.v
      local file = find(d.relpath, d.search, origin, d.is_data)
      if d.is_data then
        env.vars[d.as] = file.values
        env.vars[d.as .. "::" .. d.as] = file.values
      else
        local prefix = d.as == J.NULL and "" or d.as .. "::"
        for key, f in pairs(exports(file, depth + 1)) do env.funcs[prefix .. key] = f end
      end
    end
    return env
  end
  globals.modulemeta = function(name)
    local ok, file = pcall(find, name, nil, opts.origin, false)
    if not ok then J.err(type(file) == "table" and file.compile or "Cannot load module") end
    return file.meta
  end
  return link
end
return linker
