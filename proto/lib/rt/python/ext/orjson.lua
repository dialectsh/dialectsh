-- SPDX-License-Identifier: MIT
-- Python imports orjson for JSON byte encoding with option flags and custom object conversion.
local MAX_DEPTH = 254
local MAX_SAFE_INTEGER = 9007199254740991
local UINT64_MAX_TEXT = "18446744073709551615"
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local bindExtension = R.need("python/extargs")(P)
  local B,N = P.builtins,P.none
  local json = P.import_name("json",nil,0)
  local decode = P.attr(json,"JSONDecodeError")
  G.JSONDecodeError = P.class("JSONDecodeError",{decode},{})
  G.JSONEncodeError = B.TypeError
  -- Order fixes the public option bits and the validation limit.
  -- The two zero-valued aliases stay outside this list.
  local flags = {
    "INDENT_2","NAIVE_UTC","NON_STR_KEYS","OMIT_MICROSECONDS",
    "SERIALIZE_NUMPY","SORT_KEYS","STRICT_INTEGER","UTC_Z",
    "PASSTHROUGH_SUBCLASS","PASSTHROUGH_DATETIME","APPEND_NEWLINE","PASSTHROUGH_DATACLASS"
  }
  local OPTION_LIMIT = 1 << #flags
  for i,name in ipairs(flags) do G["OPT_"..name] = 1 << (i-1) end
  G.OPT_SERIALIZE_DATACLASS,G.OPT_SERIALIZE_UUID = 0,0

  local function invalid(doc,msg,pos)
    local e = H.call(decode,msg,doc,pos or 0)
    local err = P.make_exception(G.JSONDecodeError,{P.show(e)})
    for k,v in pairs(e.attrs) do err.attrs[k] = v end
    P.raise(err)
  end
  G.loads = bindExtension("obj",1,function(s)
    if P.byte_kind(P.kind(s)) or P.is_memoryview(s) then s = P.buffer(s) end
    if type(s) ~= "string" or not utf8.len(s) then invalid("","invalid UTF-8 input") end
    local reject = P.native(function() invalid(s,"unexpected character") end)
    local ok,v = pcall(P.call,P.attr(json,"loads"),{s},{{"parse_constant",reject}})
    if ok then return v end
    if P.is_exception(v) and P.matches(v,decode) then invalid(s,v.attrs.msg,v.attrs.pos) end
    error(v,0)
  end)

  local function encoder(default,opt)
    local function flag(name) return opt & G["OPT_"..name] ~= 0 end
    local function raiseEncodeError(msg) P.fail("TypeError",msg) end
    local function formatDateTime(x,isa)
      if flag("PASSTHROUGH_DATETIME") then return x end
      local s = H.method(x,"isoformat")
      if flag("OMIT_MICROSECONDS") then s = s:gsub("%.%d+","",1) end
      if isa("datetime","datetime") then
        if flag("NAIVE_UTC") and P.attr(x,"tzinfo") == N then s = s.."+00:00" end
        if flag("UTC_Z") then s = s:gsub("%+00:00$","Z") end
      elseif isa("datetime","time") and P.attr(x,"tzinfo") ~= N then
        raiseEncodeError("datetime.time must not have tzinfo set")
      end
      return s
    end
    local function projectDataclass(x,fields)
      local d = P.dict()
      for k in P.iter(fields) do
        if k:sub(1,1) ~= "_" then P.set(d,k,P.attr(x,k)) end
      end
      return d
    end
    local function checkedInteger(x,key)
      local s = P.repr(x)
      if type(x) == "table" and (s:sub(1,1) == "-" or #s > #UINT64_MAX_TEXT or
          #s == #UINT64_MAX_TEXT and s > UINT64_MAX_TEXT) then
        raiseEncodeError("Integer exceeds 64-bit range")
      end
      if flag("STRICT_INTEGER") and (type(x) == "table" or x < -MAX_SAFE_INTEGER or x > MAX_SAFE_INTEGER) then
        raiseEncodeError("Integer exceeds 53-bit range")
      end
      if key then return s end
      return x
    end
    local function special(x)
      if P.kind(x) ~= "instance" then return x end
      local function isa(mod,key)
        local m = P.lookup(P.modules,mod)
        local cls = m and P.lookup(m.attributes,key)
        return cls and P.isinstance(x,cls)
      end
      if isa("enum","Enum") then return P.attr(x,"value") end
      if isa("uuid","UUID") then return P.show(x) end
      if isa("datetime","date") or isa("datetime","time") then
        return formatDateTime(x,isa)
      end
      local fields = H.get(x,"__dataclass_fields__")
      if fields ~= N and not flag("PASSTHROUGH_DATACLASS") then
        return projectDataclass(x,fields)
      end
      if not flag("PASSTHROUGH_SUBCLASS") then return P.payload(x) end
      return x
    end
    local active = {}
    local function convert(obj,depth,key)
      if depth > MAX_DEPTH then raiseEncodeError("Recursion limit reached") end
      local x = special(obj)
      if key and type(obj) ~= "string" and not flag("NON_STR_KEYS") then raiseEncodeError("Dict key must be str") end
      if type(x) == "string" then
        if not utf8.len(x) then raiseEncodeError("str is not valid UTF-8") end
        return x
      end
      if P.ints.isint(x) then
        return checkedInteger(x,key)
      end
      if type(x) == "number" and (x ~= x or math.abs(x) == math.huge) then x = N end
      if x == N or type(x) == "number" or type(x) == "boolean" then
        if key then return H.method(json,"dumps",x) end
        return x
      end
      if key then raiseEncodeError("Dict key is not serializable") end
      if active[obj] then raiseEncodeError("Recursion limit reached") end
      active[obj] = true
      local tag,out = P.kind(x)
      if tag == "dict" then
        out = P.dict()
        for k in P.iter(x) do
          P.set(out,convert(k,depth+1,true),convert(P.get(x,k),depth+1))
        end
      elseif tag == "tuple" or tag == "list" then
        local values = {}
        for v in P.iter(x) do values[#values+1] = convert(v,depth+1) end
        out = P.list(values)
      elseif default ~= nil and default ~= N then
        out = convert(H.call(default,obj),depth+1)
      else raiseEncodeError("Type is not JSON serializable: "..P.typeof(obj).name) end
      active[obj] = nil
      return out
    end
    return convert
  end
  G.dumps = bindExtension("obj default option",1,function(obj,default,opt)
    if opt == nil or opt == N then opt = 0 end
    if math.type(opt) ~= "integer" or opt < 0 or opt >= OPTION_LIMIT then P.fail("TypeError","Invalid opts") end
    local pretty = opt & G.OPT_INDENT_2 ~= 0
    local kw = {{"ensure_ascii",false},{"sort_keys",opt & G.OPT_SORT_KEYS ~= 0},
      {"indent",pretty and 2 or N},{"separators",P.tuple({",",pretty and ": " or ":"})}}
    local value = encoder(default,opt)(obj,0)
    local s = P.call(P.attr(json,"dumps"),{value},kw)
    if opt & G.OPT_APPEND_NEWLINE ~= 0 then s = s.."\n" end
    return P.bytes(s)
  end)
end
return M
