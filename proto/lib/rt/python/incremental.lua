-- SPDX-License-Identifier: MIT
local cjk=R.need("python/cjk_names")
local unit=R.need("python/codecs").unit
local signature="\239\187\191"

-- Keep incomplete units for the next chunk. Malformed complete units go
-- through the ordinary decoder so error handlers see them immediately.
local function complete(P,raw,name,errors)
  if name=="utf-8" then
    local i=1
    while i<=#raw do
      local n,err=unit(raw,i,errors=="surrogatepass")
      if err=="unexpected end of data" or
          (errors=="surrogatepass" and i==#raw-1 and raw:sub(i):match("^\237[\160-\191]")) then return i-1 end
      i=i+n
    end
  elseif name:match("^utf%-32") then return #raw-#raw%4
  elseif name:match("^utf%-16") then
    local n=#raw-#raw%2
    if n>0 then
      local high=raw:byte(name:find("be") and n-1 or n)
      if high>=216 and high<220 then n=n-2 end
    end
    return n
  elseif name=="idna" then
    return raw:match("^.*()%.") or 0
  elseif name=="unicode-escape" then
    local i=1
    while true do
      local start=raw:find("\\",i,true)
      if not start then break end
      if start==#raw then return start-1 end
      local key=raw:sub(start+1,start+1)
      if key=="N" then
        P.codec.acquire(true)
        if #raw==start+1 then return start-1 end
        if raw:sub(start+2,start+2)=="{" then
          local finish=raw:find("}",start+3,true)
          if not finish then return start-1 end
          i=finish+1
        else i=start+2 end
      else
        local width=({x=2,u=4,U=8})[key]
        if width and #raw-start-1<width and raw:sub(start+2):match("^%x*$") then return start-1 end
        if #raw-start<3 and raw:sub(start+1):match("^[0-7]+$") then return start-1 end
        i=start+2
      end
    end
  end
  return #raw
end

-- The flag accompanies the pending bytes in getstate. For wide codecs
-- 2 means awaiting a BOM, 1 big endian and 0 little endian.
local function initial(name,enc)
  if name=="iso2022_jp" then return enc and 0x424200 or 0x424242 end
  if name=="utf-16" or name=="utf-32" then return 2 end
  return name=="utf-8-sig" and 1 or 0
end

local function decode(P,name,raw,errors,final,state)
  if name=="utf-7" then return R.need("python/utf7").decode(P,raw,errors,final) end
  if cjk[name] then return R.need("python/cjk").decode(P,name,raw,errors,final,state) end
  local skip=0
  if name=="utf-8-sig" then
    if state==1 then
      if #raw<3 and signature:sub(1,#raw)==raw then return "",0,state end
      if raw:sub(1,3)==signature then skip=3 end
    end
    name,state="utf-8",0
  elseif initial(name)==2 then
    local width=name=="utf-16" and 2 or 4
    if state==2 then
      if #raw<width then
        if final and #raw>0 then return P.codec.decode(raw,name,errors),#raw,state end
        return "",0,state
      end
      if string.unpack(">I"..width,raw)==0xfeff then state=1
      elseif string.unpack("<I"..width,raw)==0xfeff then state=0
      else
        local n=final and #raw or complete(P,raw,name,errors)
        P.codec.decode(raw:sub(1,n),name,errors)
        if n==0 then return "",0,state end
        P.fail("UnicodeDecodeError",name,P.bytes(raw),0,width,"Stream does not start with BOM")
      end
      local endian=name..(state==1 and "-be" or "-le")
      local n=final and #raw or complete(P,raw,endian,errors)
      return P.codec.decode(raw:sub(1,n),name,errors),n,state
    end
    name=name..(state==1 and "-be" or "-le")
  end
  local n=final and #raw or complete(P,raw,name,errors)
  return P.codec.decode(raw:sub(skip+1,n),name,errors),n,state
end

return function(P,G)
  local H=R.need("python/stdlib")(P)
  local method,N=P.native_method,P.none
  local function abstract() P.fail("NotImplementedError") end
  for _,mode in ipairs({"encode","decode"}) do
    local enc=mode=="encode"
    local title=enc and "IncrementalEncoder" or "IncrementalDecoder"
    local empty=enc and "" or P.bytes("")
    local function reset(a)
      a[1].attrs.buffer=empty
      a[1].flag=initial(a[1].codec,enc)
      return N
    end
    local base={
      __module__="codecs",
      __init__=method(function(a,k)
        a[1].attrs.errors=a[2] or H.options(k).errors or "strict"
        return reset(a)
      end),
      [mode]=method(abstract),
      reset=method(reset),
      getstate=method(function(a)
        local self=a[1]
        if enc then return self.flag or 0 end
        return P.tuple({self.attrs.buffer,self.flag or 0})
      end),
      setstate=method(function(a)
        local self,state=a[1],a[2]
        if not enc then
          self.attrs.buffer=P.get(state,0)
          state=P.get(state,1)
        end
        self.flag=state
        return N
      end)
    }
    G[title]=H.class(title,base)
    local hook="_buffer_"..mode
    local buffered={
      __module__="codecs",
      [hook]=method(abstract),
      [mode]=method(function(a,k)
        local self,input=a[1],a[2] or H.options(k).input
        if enc and type(input)~="string" then
          P.fail("TypeError", P.must_be("encode() argument 1","str",input))
        end
        local t=self.attrs
        local raw=enc and t.buffer..input or P.buffer(t.buffer)..P.buffer(input)
        local final=a[3] or H.options(k).final or false
        local pair=H.method(self,hook,enc and raw or P.bytes(raw),t.errors,final)
        local used=P.get(pair,1)
        if enc then t.buffer=raw:sub(utf8.offset(raw,used+1) or #raw+1)
        else t.buffer=P.bytes(raw:sub(used+1)) end
        return P.get(pair,0)
      end)
    }
    if enc then
      buffered.getstate=method(function(a) return a[1].attrs.buffer~="" and a[1].attrs.buffer or 0 end)
      buffered.setstate=method(function(a)
        a[1].attrs.buffer=P.truth(a[2]) and a[2] or ""
        return N
      end)
    end
    G["Buffered"..title]=P.class("Buffered"..title,{G[title]},buffered)
  end

  local function classes(name)
    local module="encodings."..(name=="iso8859-1" and "latin_1" or name:gsub("-","_"))
    local function init(a,k,enc)
      local self=a[1]
      self.codec,self.flag=name,initial(name,enc)
      self.attrs.errors=a[2] or H.options(k).errors or "strict"
      self.attrs.buffer=P.bytes("")
      return N
    end
    local encoder=P.class("IncrementalEncoder",{G.IncrementalEncoder},{
      __module__=module,
      __init__=method(function(a,k) return init(a,k,true) end),
      encode=method(function(a,k)
        local self=a[1]
        local codec=name
        if self.flag==0 and initial(name)>0 then codec=name=="utf-8-sig" and "utf-8" or name.."-le" end
        local input=a[2] or H.options(k).input
        if type(input)~="string" then P.fail("TypeError", P.must_be("encode() argument 1","str",input)) end
        if name=="iso2022_jp" then
          local final=P.truth(a[3] or H.options(k).final or false)
          local raw,state=R.need("python/cjk").encode(P,name,input,self.attrs.errors,final,self.flag)
          self.flag=state
          return P.bytes(raw)
        end
        local raw=P.codec.encode(input,codec,self.attrs.errors)
        self.flag=0
        return P.bytes(raw)
      end)
    })
    if name=="idna" then
      encoder=P.class("IncrementalEncoder",{G.BufferedIncrementalEncoder},{
        __module__=module,
        _buffer_encode=method(function(a)
          local input=a[2]
          local used=P.truth(a[4]) and #input or complete(P,input,name,a[3])
          local prefix=input:sub(1,used)
          return P.tuple({P.bytes(P.codec.encode(prefix,name,a[3])),P.length(prefix)})
        end)
      })
    end
    local simple=name=="ascii" or name=="iso8859-1" or name:match("^cp") and not cjk[name] or name=="punycode"
    local parent=simple and G.IncrementalDecoder or G.BufferedIncrementalDecoder
    local decoder=P.class("IncrementalDecoder",{parent},{
      __module__=module,
      decode=simple and method(function(a,k)
        return P.codec.decode(P.buffer(a[2] or H.options(k).input),name,a[1].attrs.errors)
      end) or nil,
      __init__=method(init),
      _buffer_decode=method(function(a)
        local text,n,state=decode(P,name,P.buffer(a[2]),a[3],P.truth(a[4]),a[1].flag)
        a[1].flag=state
        return P.tuple({text,n})
      end)
    })
    return encoder,decoder
  end
  return classes,function(name,raw,errors,final)
    local text,n=decode(P,name,raw,errors,final,initial(name))
    return P.tuple({text,n})
  end
end
