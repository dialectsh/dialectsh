-- SPDX-License-Identifier: MIT
-- After a Lua module initializes, the classes it defined take its name as
-- __module__ (repr, pickle by reference and traceback names need it). Classes
-- that CPython writes in Python also accept attribute assignment, as tests do
-- with mock.patch.object(tarfile.TarFile, ...); C types stay immutable.
local C_MODULES = {}
for name in ([[array binascii builtins cmath datetime decimal errno faulthandler fcntl gc grp io itertools
  marshal math mmap operator posix pwd pyexpat readline resource select signal sqlite3 struct sys syslog
  termios time types unicodedata zlib]]):gmatch("%S+") do
  C_MODULES[name] = true
end
-- C types that pure Python modules re-export under their own name.
local C_CLASSES = {
  collections = {deque = true, defaultdict = true, OrderedDict = true},
  functools = {partial = true},
  asyncio = {Future = true, Task = true},
  queue = {SimpleQueue = true},
  re = {Pattern = true, Match = true},
  pickle = {Pickler = true, Unpickler = true},
  csv = {Error = true},
  hashlib = {},
  os = {stat_result = true, statvfs_result = true, DirEntry = true, terminal_size = true, times_result = true,
    uname_result = true},
  threading = {local_ = true},
  ["xml.etree.ElementTree"] = {Element = true},
}

return function(P)
  local kind = P.kind
  function P.compiled_module(module)
    return C_MODULES[module:match("^[^.]+")] == true or module:sub(1, 1) == "_"
  end
  local function compiled_in_c(module, cls)
    local root = module:match("^[^.]+")
    if C_MODULES[root] or root:sub(1, 1) == "_" then return true end
    local classes = C_CLASSES[module]
    return classes ~= nil and classes[cls.name] == true
  end
  return function(module, mapping, first_serial)
    if module == "builtins" or module == "types" or module == "__main__" then return end
    for _, key in ipairs(mapping.keys) do
      local value = P.lookup(mapping, key)
      if value ~= nil and kind(value) == "class" and value.name == key and (value.serial or 0) > first_serial then
        local own = value.namespace.__module__
        if own == nil then
          own = module
          value.namespace.__module__ = module
          value.cache.__module__ = nil
          if value.mapping then P.set(value.mapping, "__module__", module) end
        end
        own = P.payload(own)
        if not value.order and type(own) == "string" and not compiled_in_c(own, value) then
          -- A heap type's instances need the weakref flag that a native type implies.
          value.order, value.weakref = {}, true
        end
      end
    end
  end
end
