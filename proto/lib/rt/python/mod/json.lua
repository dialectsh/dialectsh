-- SPDX-License-Identifier: MIT
-- Python imports json for JSON encoding and decoding and the corresponding Python classes.
local M = {package = true}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N,nativeMethod = P.builtins,P.none,P.native_method
  local read = R.need("python/json_read")(P,G,H)
  P.json_read = read
  local escapes = {['"']='\\"',["\\"]="\\\\",["\b"]="\\b",["\f"]="\\f",["\n"]="\\n",["\r"]="\\r",["\t"]="\\t"}
  local encode_keys = {skipkeys=true,ensure_ascii=true,check_circular=true,allow_nan=true,
    sort_keys=true,indent=true,separators=true,default=true}
  local function encoding(s)
    local a,b,c,d=s:byte(1,4)
    if a==255 and b==254 then return c==0 and d==0 and "utf-32" or "utf-16" end
    if a==254 and b==255 then return "utf-16" end
    if a==0 and b==0 and c==254 and d==255 then return "utf-32" end
    if d then
      if a==0 then return b==0 and "utf-32-be" or "utf-16-be" end
      if b==0 then return c==0 and d==0 and "utf-32-le" or "utf-16-le" end
    elseif #s==2 then
      if a==0 then return "utf-16-be" end
      if b==0 then return "utf-16-le" end
    end
    return "utf-8"
  end
  local decode_keys = {object_hook=true,parse_float=true,parse_int=true,parse_constant=true,
    strict=true,object_pairs_hook=true}
  local flags = {skipkeys=true,ensure_ascii=true,check_circular=true,allow_nan=true,sort_keys=true,strict=true}
  local function settings(encoder,kw)
    local allowed = encoder and encode_keys or decode_keys
    local opts = H.options(kw)
    for k,v in pairs(opts) do
      if not allowed[k] then P.fail("TypeError","unexpected keyword argument '"..k.."'") end
      if flags[k] then opts[k] = P.truth(v) end
    end
    return opts
  end
  local function write(obj,o,level)
    local indent = o.indent
    if indent == N then indent = nil end
    if indent ~= nil and type(indent) ~= "string" then indent = (" "):rep(math.max(0,P.index(indent))) end
    local comma,colon = indent and "," or ", ",": "
    if o.separators and o.separators ~= N then comma,colon = table.unpack(H.array(o.separators)) end
    if type(comma)~="string" or type(colon)~="string" then
      P.fail("TypeError", P.must_be("a separator","str",type(comma)~="string" and comma or colon))
    end
    local function quote(s)
      if o.encoder~=nil then
        local text=P.payload(H.call(o.encoder,s))
        if type(text)~="string" then P.fail("TypeError","encoder must return a string") end
        return text
      end
      if not s:find('["\\%z\1-\31\127-\255]') then return '"'..s..'"' end
      local parts = {'"'}
      for _,n in utf8.codes(s,true) do
        local c = utf8.char(n)
        if escapes[c] then c = escapes[c]
        elseif n < 32 or (o.ensure_ascii ~= false and n >= 127) then
          if n > 65535 then
            n = n-65536
            parts[#parts+1] = ("\\u%04x"):format(0xd800+n//1024)
            n = 0xdc00+n%1024
          end
          c = ("\\u%04x"):format(n)
        end
        parts[#parts+1] = c
      end
      return table.concat(parts)..'"'
    end
    local function scalar(x)
      if x == N then return "null" end
      if type(x) == "boolean" then return tostring(x) end
      if P.ints.isint(x) then return P.repr(x) end
      if type(x) == "number" then
        if x == x and math.abs(x) ~= math.huge then return P.repr(x) end
        if o.allow_nan == false then P.fail("ValueError","Out of range float values are not JSON compliant: "..P.repr(x)) end
        return x ~= x and "NaN" or x > 0 and "Infinity" or "-Infinity"
      end
    end
    local active = {}
    local markers=o.markers and o.markers~=N and P.payload(o.markers)
    local depth=0
    local function encode(original,pad)
      local x = P.payload(original)
      if type(x) == "string" then return quote(x) end
      local text = scalar(x)
      if text then return text end
      local id=markers and H.call(B.id,original)
      if active[x] or markers and P.has(markers,id) then
        if o.check_circular == false then
          P.fail("RecursionError", "maximum recursion depth exceeded while encoding a JSON object")
        end
        P.fail("ValueError","Circular reference detected")
      end
      if markers then P.set(markers,id,original) end
      active[x] = true
      depth=depth+1
      if depth>1000 then
        P.fail("RecursionError", "maximum recursion depth exceeded while encoding a JSON object")
      end
      local tag = P.kind(x)
      if tag == "dict" or tag == "list" or tag == "tuple" then
        local object = tag == "dict"
        local left,right = object and "{" or "[",object and "}" or "]"
        local nextpad = pad .. (indent or "")
        local items = {}
        local source = x
        if object and x.n > 0 then
          source = H.method(original,"items")
          if P.truth(o.sort_keys or false) then source = H.call(B.sorted,source) end
        end
        for k in P.iter(source) do
          if object then
            local pair = P.payload(k)
            if P.kind(pair) ~= "tuple" or pair.n ~= 2 then P.fail("ValueError","items must return 2-tuples") end
            local keyobj,value = pair.data[1],pair.data[2]
            local raw = P.payload(keyobj)
            local key = type(raw) == "string" and raw or scalar(raw)
            if key then items[#items+1] = quote(key)..colon..encode(value,nextpad)
            elseif not o.skipkeys then P.fail("TypeError","keys must be str, int, float, bool or None, not "..P.typeof(keyobj).name) end
          else items[#items+1] = encode(k,nextpad) end
        end
        local line = indent and "\n"..nextpad or ""
        if #items == 0 then text = left..right
        else text = left..line..table.concat(items,comma..line)..(indent and "\n"..pad or "")..right end
      elseif o.default and o.default ~= N then text = encode(H.call(o.default,original),pad)
      else P.fail("TypeError","Object of type "..P.typeof(original).name.." is not JSON serializable") end
      if markers then P.pop(markers,id,N) end
      active[x] = nil
      depth=depth-1
      return text
    end
    local pad=""
    if level and indent and #indent>0 and level>0 then
      if level>math.maxinteger//#indent then P.fail("OverflowError", "the indentation is too long") end
      pad=indent:rep(level)
    end
    return encode(obj,pad)
  end
  P.json_write=write
  for _,encoder in ipairs({true,false}) do
    local ns,fn = {},encoder and write or read
    local cls = H.class(encoder and "JSONEncoder" or "JSONDecoder",ns)
    G[cls.name] = cls
    ns.__init__ = nativeMethod(function(a,kw)
      if #a ~= 1 then P.bad_call(a, nil, 1, 1) end
      a[1].options = settings(encoder,kw)
      if not encoder then
        a[1].attrs.memo=P.dict()
        a[1].options.memo=a[1].attrs.memo
      end
      if encoder and (not a[1].options.default or a[1].options.default == N) then a[1].options.default = H.get(a[1],"default") end
      return N
    end)
    ns[encoder and "encode" or "decode"] = nativeMethod(function(a) return fn(a[2],a[1].options) end)
  end
  local enc,dec = G.JSONEncoder.namespace,G.JSONDecoder.namespace
  enc.default = nativeMethod(function(a)
    P.fail("TypeError","Object of type "..P.typeof(a[2]).name.." is not JSON serializable")
  end)
  enc.iterencode = nativeMethod(function(a)
    return P.iter_object(P.list({write(a[2],a[1].options)}))
  end)
  dec.raw_decode = nativeMethod(function(a,kw)
    return read(a[2],a[1].options,P.index(a[3] or H.options(kw).idx or 0))
  end)
  local function entry(encoder,file)
    local names = encoder and {"obj","fp"} or {file and "fp" or "s"}
    local count = file and #names or 1
    return P.native(function(a,kw)
      if #a > count then P.too_many(#a,count,count) end
      local options,cls = {},N
      for _,pair in ipairs(kw) do
        local key = pair[1]
        if key == "cls" then cls = pair[2]
        elseif key == names[1] or count == 2 and key == "fp" then
          local i = key == names[1] and 1 or 2
          if a[i] ~= nil then P.bad_keyword(key,true) end
          a[i] = pair[2]
        else options[#options+1] = pair end
      end
      if a[1] == nil or count == 2 and a[2] == nil then P.missing_arguments(a,names,count) end
      local x = a[1]
      if file and not encoder then x = H.method(x,"read") end
      if not encoder and type(P.payload(x))~="string" and P.kind(P.payload(x))~="bytes" and P.kind(P.payload(x))~="bytearray" then
        P.fail("TypeError","the JSON object must be str, bytes or bytearray, not "..P.typeof(x).name)
      end
      if not encoder and P.byte_kind(P.kind(P.payload(x))) then
        x = H.method(P.import_module("codecs",0),"decode",x,encoding(P.buffer(x)),"surrogatepass")
        if x:sub(1,3) == "\u{feff}" then x = x:sub(4) end
      end
      local result
      if cls ~= N then result = H.method(P.call(cls,{},options),encoder and "encode" or "decode",x)
      elseif encoder then result = write(x,settings(encoder,options))
      else result = read(x,settings(encoder,options)) end
      if file and encoder then
        H.method(a[2],"write",result)
        return N
      end
      return result
    end)
  end
  G.dumps,G.dump = entry(true,false),entry(true,true)
  G.loads,G.load = entry(false,false),entry(false,true)
  for _,name in ipairs({"encoder","decoder","scanner"}) do
    G[name]=P.import_module("json."..name,0)
  end
  local native
  if P.lookup(P.modules,"_json")~=N then native=P.import_module("_json",0) end
  local function helper(module,name)
    local fallback=P.attr(module,name)
    local fast=native and P.attr(native,name) or N
    P.setattr(module,"py_"..name,fallback)
    P.setattr(module,"c_"..name,fast)
    if fast~=N then P.setattr(module,name,fast) end
  end
  helper(G.encoder,"encode_basestring")
  helper(G.encoder,"encode_basestring_ascii")
  helper(G.decoder,"scanstring")
  helper(G.scanner,"make_scanner")
  P.setattr(G.encoder,"c_make_encoder",native and P.attr(native,"make_encoder") or N)
  P.setattr(G.encoder,"JSONEncoder",G.JSONEncoder)
  P.setattr(G.decoder,"JSONDecoder",G.JSONDecoder)
  P.setattr(G.decoder,"JSONDecodeError",G.JSONDecodeError)
end
return M
