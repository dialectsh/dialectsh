-- SPDX-License-Identifier: MIT
local M = {}

local function list_modules(P)
  local names, seen = {}, {}
  R.need("python/repl_complete").modules(P, "", function(name)
    if name and not seen[name] then
      names[#names + 1] = name
      seen[name] = true
    end
  end)
  table.sort(names)
  P.write(table.concat(names, " ") .. "\n")
end

local function query(P, globals, builtins, topic)
  if type(topic) == "string" then
    if topic == "modules" then
      list_modules(P)
      return
    end
    if topic == "keywords" then
      local words = P.attr(P.import_module("keyword", 0), "kwlist")
      P.write(table.concat(words.data, " ") .. "\n")
      return
    end
    local obj = P.read_name(globals, topic)
    if obj == nil then obj = P.read_name(builtins, topic) end
    if obj == nil then
      local ok, mod = pcall(P.import_module, topic, 0)
      if not ok then
        if not P.is_exception(mod) or not P.matches(mod, P.builtins.ImportError) then error(mod, 0) end
        P.write("No Python documentation found for " .. P.repr(topic) .. ".\n")
        return
      end
      obj = mod
    end
    topic = obj
  end
  if P.kind(topic) == "native" and not P.is_type(topic) then
    for name, value in pairs(P.builtins) do
      if value == topic then
        local inspect = P.import_module("inspect", 0)
        local ok, sig = pcall(P.call, P.attr(inspect, "signature"), {topic}, {})
        P.write("Help on built-in function " .. name .. " in module builtins:\n\n")
        P.write(name .. (ok and P.show(sig) or "(...)") .. "\n")
        return
      end
    end
  end
  local doc = P.import_module("pydoc", 0)
  local render = P.attr(doc, "render_doc")
  P.write(P.call(render, {topic, "Help on %s:"}, {}) .. "\n")
end

function M.install(P, globals, sys, terminal)
  local builtins = P.default_builtins()
  local helpers = {}
  local function helper(name, cls, message, call)
    local typ = P.class(cls, {}, {
      __repr__ = P.native_method(function() return message end),
      __call__ = P.native_method(function(args, kw)
        table.remove(args, 1)
        return call(args, kw)
      end),
    })
    helpers[name] = P.instance(typ)
    P.set(builtins, name, helpers[name])
  end
  local exit = P.attr(sys, "exit")
  for _, name in ipairs({"exit", "quit"}) do
    helper(name, "Quitter", "Use " .. name .. "() or Ctrl-D (i.e. EOF) to exit", function(args, kw)
      return P.call(exit, args, kw)
    end)
  end

  local display = P.interactive
  function P.interactive(value)
    if value == P.none then return end
    P.set(builtins, "_", P.none)
    display(value)
    P.set(builtins, "_", value)
  end

  helper("help", "_Helper", "Type help() for interactive help, or help(object) for help about object.", function(args, kw)
    if #kw > 0 or #args > 1 then P.fail("TypeError") end
    if #args == 1 then
      query(P, globals, builtins, args[1])
    else
      P.write("Welcome to Python's help utility!\nEnter a name, modules or keywords. Enter q to quit.\n")
      local read = terminal and R.need("python/repl_editor").help() or function()
        P.write("help> ")
        return P.call(P.attr(P.attr(sys, "stdin"), "readline"), {}, {})
      end
      while true do
        local topic = (read() or ""):match("^%s*(.-)%s*$")
        if topic == "" or topic == "q" or topic == "quit" or topic == "exit" then break end
        query(P, globals, builtins, topic)
      end
      P.write("You are now leaving help and returning to the Python interpreter.\n")
    end
    return P.none
  end)
  return helpers
end
return M
