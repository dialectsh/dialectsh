-- SPDX-License-Identifier: MIT
-- Decode JSON text for the json module.
local textindex = R.need("python/textindex")
local function reader(P,G,H)
  local N,B = P.none,P.builtins
  G.JSONDecodeError = P.class("JSONDecodeError",{B.ValueError},{})
  local function exception(msg,s,pos,cls)
    local prefix = s:sub(1,(utf8.offset(s,pos+1) or #s+1)-1)
    local _,lines = prefix:gsub("\n","")
    local col = P.length(prefix:match("^.*\n(.*)$") or prefix)+1
    local text = ("%s: line %d column %d (char %d)"):format(msg,lines+1,col,pos)
    local e = P.make_exception(cls or G.JSONDecodeError,{text})
    e.attrs.msg,e.attrs.doc,e.attrs.pos = msg,s,pos
    e.attrs.lineno,e.attrs.colno = lines+1,col
    return e
  end
  G.JSONDecodeError.constructor = P.native(function(a) return exception(table.unpack(a)) end)
  local escapes = {['"']='"',["\\"]="\\",["/"]="/",b="\b",f="\f",n="\n",r="\r",t="\t"}
  local cleanup={__close=function(scope) H.method(scope.memo,"clear") end}
  return function(s,o,index,scan)
    local scope <close> = o.memo and setmetatable({memo=o.memo},cleanup)
    s = P.payload(s)
    if type(s) ~= "string" then
      P.fail("TypeError", "the JSON object must be str, bytes or bytearray, not " .. P.type_name(s))
    end
    local i = 1
    local function bad(msg,pos)
      P.raise(exception(msg,s,P.length(s:sub(1,(pos or i)-1)),o.error_class))
    end
    local function space()
      i = s:match("^[ \n\r\t]*()",i)
      return s:sub(i,i)
    end
    local function quoted(start)
      local out = {}
      if not start then start,i = i,i+1 end
      while true do
        local j = s:find('["\\%z\1-\31]',i)
        if not j then bad("Unterminated string starting at",start) end
        out[#out+1] = s:sub(i,j-1)
        local c = s:sub(j,j)
        i = j+1
        if c == '"' then return table.concat(out) end
        if c ~= "\\" then
          if o.strict ~= false then bad("Invalid control character at",j) end
          out[#out+1] = c
        else
          c = s:sub(i,i)
          if c == "u" then
            local code = tonumber(s:match("^u(%x%x%x%x)",i) or "",16)
            if not code then bad("Invalid \\uXXXX escape") end
            i = i+5
            if code >= 0xd800 and code <= 0xdbff then
              local low = tonumber(s:match("^\\u(%x%x%x%x)",i) or "",16)
              if low and low >= 0xdc00 and low <= 0xdfff then
                code = 65536+(code-0xd800)*1024+low-0xdc00
                i = i+6
              end
            end
            out[#out+1] = utf8.char(code)
          elseif escapes[c] then
            out[#out+1],i = escapes[c],i+1
          elseif c == "" then bad("Unterminated string starting at",start)
          else bad("Invalid \\escape",j) end
        end
      end
    end
    local function hook(f,x)
      if f and f ~= N then return H.call(f,x) end
      return x
    end
    local literals = {["true"]=true,["false"]=false,null=N,NaN=0/0,Infinity=math.huge,["-Infinity"]=-math.huge}
    local depth=0
    local function value()
      local c = space()
      if c == '"' then return quoted() end
      if c == "[" or c == "{" then
        local object = c == "{"
        depth=depth+1
        if depth>1000 then
          P.fail("RecursionError",
            "maximum recursion depth exceeded while decoding a JSON " .. (object and "object" or "array") .. " from a unicode string")
        end
        local close = object and "}" or "]"
        local out,d = P.list({}),P.dict()
        i = i+1
        if space() ~= close then
          while true do
            if object then
              if space() ~= '"' then bad("Expecting property name enclosed in double quotes") end
              local k = quoted()
              if o.memo then k=H.method(o.memo,"setdefault",k,k) end
              if space() ~= ":" then bad("Expecting ':' delimiter") end
              i = i+1
              local v = value()
              P.set(d,k,v)
              P.push(out,P.tuple({k,v}))
            else P.push(out,value()) end
            if space() == close then break end
            if s:sub(i,i) ~= "," then bad("Expecting ',' delimiter") end
            local comma = i
            i = i+1
            if space() == close then bad("Illegal trailing comma before end of "..(object and "object" or "array"),comma) end
          end
        end
        i = i+1
        depth=depth-1
        if not object then return out end
        if o.object_pairs_hook and o.object_pairs_hook ~= N then return hook(o.object_pairs_hook,out) end
        return hook(o.object_hook,d)
      end
      for word,v in pairs(literals) do
        if s:sub(i,i+#word-1) == word then
          i = i+#word
          if type(v) == "number" and o.parse_constant and o.parse_constant ~= N then return hook(o.parse_constant,word) end
          return v
        end
      end
      local start = i
      i = s:match("^%-?0()",i) or s:match("^%-?[1-9]%d*()",i)
      if not i then bad("Expecting value",start) end
      local stop = i
      i = s:match("^%.%d+()",i) or i
      i = s:match("^[eE][+-]?%d+()",i) or i
      local f,base = o.parse_int,B.int
      if i ~= stop then f,base = o.parse_float,B.float end
      return H.call(f and f ~= N and f or base,s:sub(start,i-1))
    end
    if scan then
      if index < 0 or index > P.length(s) then P.fail("ValueError","end is out of bounds") end
      i = textindex.place(s,index+1)
      local result = quoted(index > 0 and textindex.place(s,index) or 1)
      return P.tuple({result,textindex.count(s,i)})
    end
    if index ~= nil then
      if index < 0 then P.fail("ValueError","idx cannot be negative") end
      if index >= P.length(s) then bad("Expecting value",#s+1) end
      i = textindex.place(s,index+1)
      if s:sub(i,i):match("%s") then bad("Expecting value") end
      local x = value()
      return P.tuple({x,textindex.count(s,i)})
    end
    if s:sub(1,3) == "\u{feff}" then bad("Unexpected UTF-8 BOM (decode using utf-8-sig)") end
    local result = value()
    if space() ~= "" then bad("Extra data") end
    return result
  end
end
return reader
