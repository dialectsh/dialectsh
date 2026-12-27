-- SPDX-License-Identifier: MIT
-- Python imports mimetypes for guessing media types from filenames, as Python's documentation describes it. The table is
-- python/mediatypes.lua; the system's /etc/mime.types and its like are read on first use.
local M = {}
function M.init(P, G)
  local S = R.need("python/stdlib")(P)
  local H = R.need("python/oshost").new(P, G)
  local bind = R.need("python/testargs")(P)
  local tables = R.need("python/mediatypes")
  local B, N, method = P.builtins, P.none, P.native_method

  local function typemap(rows)
    local map = P.dict()
    for _, row in ipairs(rows) do
      for ext in row[2]:gmatch("%S+") do P.set(map, "." .. ext, row[1]) end
    end
    return map
  end
  local function pairmap(rows)
    local map = P.dict()
    for _, row in ipairs(rows) do
      local key, value = row:match("^(%S+) (%S+)$")
      P.set(map, key, value)
    end
    return map
  end
  G.types_map, G.common_types = typemap(tables.types), typemap(tables.common)
  G.encodings_map, G.suffix_map = pairmap(tables.encodings), pairmap(tables.suffixes)
  G.knownfiles, G.inited = P.list({table.unpack(tables.files)}), false
  -- (what a new data base starts from, whatever the program does to the maps above)
  local first = {types=G.types_map, common=G.common_types, encodings=G.encodings_map, suffixes=G.suffix_map}
  for key, map in pairs(first) do first[key] = S.call(B.dict, map) end

  -- (a name in bytes is decoded, as os.fsdecode does)
  local function text(path)
    path = H.fspath(path)
    return P.kind(path) == "bytes" and H.host(path.raw) or P.payload(path)
  end
  local function lower(value)
    if type(value) ~= "string" then
      P.fail("AttributeError", "'" .. P.type_name(value) .. "' object has no attribute 'lower'")
    end
    return S.method(value, "lower")
  end
  -- (types_map and types_map_inv hold the common types first, the strict ones second)
  local function side(db, name, strict)
    return P.get(P.attr(db, name), P.truth(strict) and 1 or 0)
  end

  -- the name without its extension, and that with its dot; a name that starts with its only dot has none
  local function split(path)
    local dir, base = path:match("^(.*/)([^/]*)$")
    if not dir then dir, base = "", path end
    local stem, ext = base:match("^(%.*[^.].*)(%.[^.]*)$")
    if not stem then return path, "" end
    return dir .. stem, ext
  end

  local function guess_path(db, path, strict)
    local base, ext = split(path)
    local suffixes = P.attr(db, "suffix_map")
    while true do
      local longer = P.lookup(suffixes, lower(ext))
      if longer == nil then break end
      base, ext = split(base .. longer)
    end
    local encoding = P.lookup(P.attr(db, "encodings_map"), ext)
    if encoding ~= nil then base, ext = split(base) end
    ext = lower(ext)
    local found = P.lookup(side(db, "types_map", true), ext)
    if found == nil and not P.truth(strict) then found = P.lookup(side(db, "types_map", false), ext) end
    return P.tuple({found == nil and N or found, encoding == nil and N or encoding})
  end

  -- data:[TYPE][;PARAMETER...],CONTENT names its type itself: text/plain without one
  local function guess_data(rest)
    local head = rest:match("^([^,]*),")
    if not head then return P.tuple({N, N}) end
    local kind = head:match("^[^;]*")
    if kind:find("=", 1, true) or not kind:find("/", 1, true) then kind = "text/plain" end
    return P.tuple({kind, N})
  end

  local function guess_url(db, url, strict)
    -- (one letter before the colon is a drive)
    local scheme, rest = url:match("^(%a[%w+.-]+):(.*)$")
    if not scheme then return guess_path(db, url, strict) end
    if scheme:lower() == "data" then return guess_data(rest) end
    local parts = S.method(P.import_module("urllib.parse", 0), "urlparse", url)
    return guess_path(db, P.attr(parts, "path"), strict)
  end

  local function add_type(db, kind, ext, strict)
    P.set(side(db, "types_map", strict), ext, kind)
    local inverse = side(db, "types_map_inv", strict)
    local known = P.lookup(inverse, kind)
    if known == nil then
      known = P.list({})
      P.set(inverse, kind, known)
    end
    if not P.truth(S.method(known, "__contains__", ext)) then S.method(known, "append", ext) end
    return N
  end

  local function extensions(db, kind, strict)
    kind = lower(kind)
    local found = S.call(B.list, P.lookup(side(db, "types_map_inv", true), kind) or P.list({}))
    if not P.truth(strict) then
      for ext in P.iter(P.lookup(side(db, "types_map_inv", false), kind) or P.list({})) do
        if not P.truth(S.method(found, "__contains__", ext)) then S.method(found, "append", ext) end
      end
    end
    return found
  end

  -- "TYPE EXTENSION..." on each line, a word that starts with # begins a comment
  local function read_lines(db, stream, strict)
    for line in P.iter(stream) do
      local kind
      for word in line:gmatch("%S+") do
        if word:sub(1, 1) == "#" then break end
        if kind then S.method(db, "add_type", kind, "." .. word, strict) else kind = word end
      end
    end
    return N
  end
  local function read_file(db, name, strict)
    local stream = P.call(B.open, {name}, {{"encoding", "utf-8"}})
    local ok, err = P.pcall(read_lines, db, stream, strict)
    S.method(stream, "close")
    if not ok then error(err, 0) end
    return N
  end

  local ns = {}
  local MimeTypes = S.class("MimeTypes", ns)
  G.MimeTypes = MimeTypes
  ns.__init__ = method(function(a, k)
    local o = bind(a, k, "self filenames strict", 1)
    local db = o.self
    if not P.truth(G.inited) then S.call(G.init) end
    P.setattr(db, "encodings_map", S.call(B.dict, first.encodings))
    P.setattr(db, "suffix_map", S.call(B.dict, first.suffixes))
    P.setattr(db, "types_map", P.tuple({P.dict(), P.dict()}))
    P.setattr(db, "types_map_inv", P.tuple({P.dict(), P.dict()}))
    for strict, map in pairs({[true]=first.types, [false]=first.common}) do
      for ext in P.iter(map) do S.method(db, "add_type", P.get(map, ext), ext, strict) end
    end
    for name in P.iter(o.filenames or P.tuple({})) do S.method(db, "read", name, S.optional(o.strict, true)) end
    return N
  end)
  ns.add_type = method(function(a, k)
    local o = bind(a, k, "self type ext strict", 3)
    return add_type(o.self, o.type, o.ext, S.optional(o.strict, true))
  end)
  ns.guess_type = method(function(a, k)
    local o = bind(a, k, "self url strict", 2)
    return guess_url(o.self, text(o.url), S.optional(o.strict, true))
  end)
  ns.guess_file_type = method(function(a, k)
    local o = bind(a, k, "self path strict", 2, 2)
    return guess_path(o.self, text(o.path), S.optional(o.strict, true))
  end)
  ns.guess_all_extensions = method(function(a, k)
    local o = bind(a, k, "self type strict", 2)
    return extensions(o.self, o.type, S.optional(o.strict, true))
  end)
  ns.guess_extension = method(function(a, k)
    local o = bind(a, k, "self type strict", 2)
    local found = S.method(o.self, "guess_all_extensions", o.type, S.optional(o.strict, true))
    return P.truth(found) and P.get(found, 0) or N
  end)
  ns.read = method(function(a, k)
    local o = bind(a, k, "self filename strict", 2)
    return read_file(o.self, o.filename, S.optional(o.strict, true))
  end)
  ns.readfp = method(function(a, k)
    local o = bind(a, k, "self fp strict", 2)
    return read_lines(o.self, o.fp, S.optional(o.strict, true))
  end)

  -- The module's functions are the methods of one data base, made on first use. init() makes it again; init(FILES) adds.
  local shared
  local function known(name)
    return P.truth(S.method(P.import_module("posixpath", 0), "isfile", name))
  end
  G.init = P.native(function(a, k)
    local files = bind(a, k, "files", 0).files
    if files == N then files = nil end
    G.inited = true
    local db = shared
    if not files or not db then
      db = S.call(MimeTypes)
      for name in P.iter(G.knownfiles) do
        if known(name) then
          -- (one that may not be read, by a policy that keeps /etc closed, adds nothing: the table above is enough)
          local ok, err = P.pcall(S.method, db, "read", name)
          if not ok and not (P.is_exception(err) and P.matches(err, B.PermissionError)) then error(err, 0) end
        end
      end
    end
    for name in P.iter(files or P.tuple({})) do
      if known(name) then S.method(db, "read", name) end
    end
    G.encodings_map, G.suffix_map = P.attr(db, "encodings_map"), P.attr(db, "suffix_map")
    local maps = P.attr(db, "types_map")
    G.common_types, G.types_map = P.get(maps, 0), P.get(maps, 1)
    shared = db
    return N
  end)
  for name, names in pairs({guess_type="url strict", guess_all_extensions="type strict", guess_extension="type strict",
      guess_file_type="path strict", add_type="type ext strict"}) do
    G[name] = P.native(function(a, k)
      local o = bind(a, k, names, name == "add_type" and 2 or 1, name == "guess_file_type" and 1 or nil)
      if not shared then S.call(G.init) end
      local strict = S.optional(o.strict, true)
      if name == "add_type" then return S.method(shared, name, o.type, o.ext, strict) end
      return P.call(P.attr(shared, name), {o.url or o.type or o.path}, {{"strict", strict}})
    end)
  end
  G.read_mime_types = P.native(function(a, k)
    local file = bind(a, k, "file", 1).file
    if not known(file) then return N end
    local db = S.call(MimeTypes)
    S.method(db, "read", file)
    return P.get(P.attr(db, "types_map"), 1)
  end)
end
return M
