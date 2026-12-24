-- SPDX-License-Identifier: MIT
local cjk=R.need("python/cjk_names")
local M={}
function M.init(P,G)
  local H=R.need("python/stdlib")(P)
  local N,B=P.none,P.builtins
  local classes,partial=R.need("python/incremental")(P,G)
  local streams=R.need("python/codec_streams")(P,G)
  local Info=P.class("CodecInfo",{B.tuple},{__module__="codecs"})
  Info.has_dict=true
  G.CodecInfo=Info
  local fields={"encode","decode","streamreader","streamwriter","incrementalencoder","incrementaldecoder","name","_is_text_encoding"}
  local function info(a,k)
    local opts=H.bind(a,k,fields)
    if not opts.encode or not opts.decode then P.missing_arguments(opts, {"encode", "decode"}, 2) end
    local obj=P.instance(Info)
    local items={}
    for i,key in ipairs(fields) do
      local value=H.optional(opts[key],N)
      if i<=4 then items[i]=value end
      obj.attrs[key]=value
    end
    if obj.attrs._is_text_encoding==N then obj.attrs._is_text_encoding=true end
    obj.storage=P.tuple(items)
    return obj
  end
  Info.constructor=P.native(info)
  local searches,cache={},{}
  G.register=P.native(function(a)
    if not H.call(B.callable,a[1]) then P.fail("TypeError","argument must be callable") end
    searches[#searches+1]=a[1]
    return N
  end)
  G.unregister=P.native(function(a)
    for i,fn in ipairs(searches) do
      if fn==a[1] then
        table.remove(searches,i)
        cache={}
        break
      end
    end
    return N
  end)
  local function search(key)
    if cache[key] then return cache[key] end
    for _,fn in ipairs(searches) do
      local value=H.call(fn,key)
      if value~=N then
        if not H.call(B.isinstance,value,B.tuple) or P.length(value)~=4 then
          P.fail("TypeError","codec search functions must return 4-tuples")
        end
        cache[key]=value
        return value
      end
    end
  end
  P.custom_codec=function(key)
    local obj=search(key)
    if obj then return {encode=P.get(obj,0),decode=P.get(obj,1)} end
  end
  local function builtin(name)
    local function encode(a,k)
      if type(a[1])~="string" then P.fail("TypeError", P.must_be(name.."_encode() argument 1","str",a[1])) end
      local raw=P.codec.encode(a[1],name,a[2] or H.options(k).errors)
      return P.tuple({P.bytes(raw),P.length(a[1])})
    end
    local function decode(a,k)
      local raw=P.buffer(a[1])
      if not raw then
        P.fail("TypeError", "a bytes-like object is required, not '"..P.type_name(a[1]).."'")
      end
      return P.tuple({P.codec.decode(raw,name,a[2] or H.options(k).errors),#raw})
    end
    local encoder,decoder=classes(name)
    local reader,writer=streams(encoder,decoder,decoder.namespace.__module__)
    return info({P.native(encode),P.native(decode),reader,writer,encoder,decoder,name},{})
  end
  local function lookup(name)
    if type(name)~="string" then P.fail("TypeError", P.must_be("lookup() argument","str",name)) end
    if name:find("%z") then P.fail("ValueError","embedded null character") end
    local key=name:lower():gsub("[^a-z0-9.]+","_"):gsub("^_+",""):gsub("_+$","")
    local canonical=R.need("python/codec_names")[key]
    if canonical then
      if not cache[canonical] then
        local label=canonical=="latin_1" and "iso8859-1" or canonical:gsub("_","-")
        cache[canonical]=builtin(cjk[canonical] and canonical or label)
      end
      return cache[canonical]
    end
    return search(key) or P.fail("LookupError","unknown encoding: "..name)
  end
  G.lookup=P.native(function(a) return lookup(a[1]) end)
  local getters={"getencoder","getdecoder","getreader","getwriter","getincrementalencoder","getincrementaldecoder"}
  for i,attr in ipairs(getters) do
    local key=fields[i]
    local function getter(name)
      local obj=lookup(name)
      if i<=4 then return P.get(obj,i-1) end
      local cls=H.get(obj,key)
      if cls==N then P.fail("LookupError",name) end
      return cls
    end
    G[attr]=P.native(function(a) return getter(a[1]) end)
    if i<=2 then
      G[key]=P.native(function(a,k)
        local opts=H.bind(a,k,{"obj","encoding","errors"})
        local encoding,errors=P.codec.controls(key,opts.encoding,opts.errors)
        return P.get(H.call(getter(encoding),opts.obj,errors),0)
      end)
      G[key].function_name,G[key].function_module=key,"_codecs"
    elseif i>=5 then
      local mode=i==5 and "encode" or "decode"
      G["iter"..mode]=P.native(function(a,k)
        local opts=H.options(k)
        local cls=getter(a[2] or opts.encoding)
        local obj=H.call(cls,a[3] or opts.errors or "strict")
        local source=P.iter(a[1] or opts.iterator)
        local done=false
        return P.iterator(function()
          while not done do
            local value=source()
            done=value==nil
            if done then value=i==5 and "" or P.bytes("") end
            local part=H.method(obj,mode,value,done)
            if P.truth(part) then return part end
          end
        end)
      end)
    end
  end
  G.namereplace_errors=P.native(function(a,k)
    if #a~=1 or #k>0 then P.bad_call(a, k, 1, 1) end
    local exc=a[1]
    if not P.isinstance(exc,B.UnicodeEncodeError) then
      P.fail("TypeError","don't know how to handle " .. P.typeof(exc).name .. " in error callback")
    end
    P.codec.acquire(false)
    local obj=P.payload(P.attr(exc,"object"))
    if type(obj)~="string" then P.fail("TypeError", "object attribute must be str") end
    local size=P.length(obj)
    local first=math.min(size-1,math.max(0,P.index(P.attr(exc,"start"))))
    local last=math.min(size,math.max(1,P.index(P.attr(exc,"end"))))
    local parts={}
    if size==0 then parts[1]=P.codec.escape(0)
    elseif first<last then
      local i=utf8.offset(obj,first+1)
      for _=first+1,last do
        parts[#parts+1]=P.codec.replacement(utf8.codepoint(obj,i,i,true))
        i=utf8.offset(obj,2,i)
      end
    end
    return P.tuple({table.concat(parts),last})
  end)
  G.namereplace_errors.function_name,G.namereplace_errors.function_module="namereplace_errors",P.none
  G.BOM_UTF32_LE,G.BOM_UTF32_BE=P.bytes("\255\254\0\0"),P.bytes("\0\0\254\255")
  G.BOM_UTF16_LE,G.BOM_UTF16_BE=P.bytes("\255\254"),P.bytes("\254\255")
  G.BOM_UTF8=P.bytes("\239\187\191")
  G.BOM,G.BOM_LE,G.BOM_BE=G.BOM_UTF16_LE,G.BOM_UTF16_LE,G.BOM_UTF16_BE
  G.BOM_UTF16,G.BOM_UTF32=G.BOM,G.BOM_UTF32_LE
  G.BOM32_LE,G.BOM32_BE=G.BOM_LE,G.BOM_BE
  G.BOM64_LE,G.BOM64_BE=G.BOM_UTF32_LE,G.BOM_UTF32_BE
  G.utf_7_encode=P.native(function(a,k)
    if #k>0 or #a<1 or #a>2 then P.bad_call(a, k, 1, 2) end
    return P.call(H.call(G.getencoder,"utf-7"),a,k)
  end)
  G.utf_7_decode=P.native(function(a,k)
    if #k>0 or #a<1 or #a>3 then P.bad_call(a, k, 1, 3) end
    return partial("utf-7",P.buffer(a[1]),a[2] or "strict",P.truth(a[3] or false))
  end)
  G.utf_8_decode=P.native(function(a)
    return partial("utf-8",P.buffer(a[1]),a[2] or "strict",P.truth(a[3] or false))
  end)
end
return M
