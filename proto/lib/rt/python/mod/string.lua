-- SPDX-License-Identifier: MIT
-- Python imports string for character sets and template substitution.
local M = {}
function M.init(P, G)
  local bindOptions = R.need("python/testargs")(P)
  local H = R.need("python/stdlib")(P)
  local B,N,nativeMethod = P.builtins,P.none,P.native_method
  G.ascii_lowercase = "abcdefghijklmnopqrstuvwxyz"
  G.ascii_uppercase = G.ascii_lowercase:upper()
  G.ascii_letters = G.ascii_lowercase .. G.ascii_uppercase
  G.digits,G.octdigits = "0123456789","01234567"
  G.hexdigits = G.digits .. "abcdefABCDEF"
  G.punctuation = [=[!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~]=]
  G.whitespace = " \t\n\r\v\f"
  G.printable = G.digits .. G.ascii_letters .. G.punctuation .. G.whitespace
  G.capwords = P.native(function(a,kw)
    local sep = H.options(kw).sep or a[2] or N
    local out = {}
    for word in P.iter(H.method(a[1],"split",sep)) do out[#out+1] = H.method(word,"capitalize") end
    return table.concat(out,sep == N and " " or sep)
  end)
  local ns = {delimiter="$",idpattern="[_a-z][_a-z0-9]*",braceidpattern=N,flags=2}
  G.Template = H.class("Template",ns)
  ns.__init__ = nativeMethod(function(a,k)
    local o=bindOptions(a,k,"self template",2)
    P.write_attribute(a[1],"template",o.template)
    return N
  end)
  local function pattern(obj,delimiter)
    local re=P.import_module("re",0)
    local source=H.get(obj,"pattern")
    if source~=N and type(source)~="string" then return source end
    local flags=P.index(P.attr(obj,"flags"))
    if source==N then
      local plain=P.attr(obj,"idpattern")
      local braced=P.attr(obj,"braceidpattern")
      if braced==N then braced=plain end
      local esc=H.method(re,"escape",delimiter)
      source=esc.."(?:(?P<escaped>"..esc..")|(?P<named>"..plain..")|\\{(?P<braced>"..braced..")\\}|(?P<invalid>))"
      flags=flags|256
    end
    return H.method(re,"compile",source,flags|64)
  end
  local function expand(mode)
    return nativeMethod(function(a,kw)
      local replace=mode=="substitute" or mode=="safe_substitute"
      if #a<1 or #a>(replace and 2 or 1) or not replace and #kw>0 then
        P.bad_call(a,kw,1,replace and 2 or 1)
      end
      local obj,opts=a[1],H.options(kw)
      local s,delimiter=P.attr(obj,"template"),P.attr(obj,"delimiter")
      local ids,seen,valid={},{},true
      local function substitute(args)
        local match=args[1]
        local function group(key) return H.method(match,"group",key) end
        local key=group("named")
        if key==N then key=group("braced") end
        if key~=N then
          if not seen[key] then ids[#ids+1],seen[key]=key,true end
          if replace then
            local v=opts[key]
            if v==nil and a[2]~=nil then
              local ok,result=pcall(P.get,a[2],key)
              if ok then v=result
              elseif not P.is_exception(result) or not P.matches(result,B.KeyError) then error(result,0) end
            end
            if v~=nil then return P.show(v) end
            if mode=="substitute" then P.fail("KeyError",key) end
          end
        elseif group("escaped")~=N then return delimiter
        elseif group("invalid")~=N then
          valid=false
          if mode=="substitute" then
            local pos=H.method(match,"start","invalid")
            local before=P.get(s,H.call(B.slice,0,pos))
            local _,lines=before:gsub("\n","")
            local col=math.max(1,P.length(before:match("^.*\n(.*)$") or before))
            P.fail("ValueError","Invalid placeholder in string: line "..(lines+1)..", col "..col)
          end
        else P.fail("ValueError","Unrecognized named group in pattern") end
        return H.method(match,"group")
      end
      local result=H.method(pattern(obj,delimiter),"sub",P.native(substitute),s)
      if mode=="is_valid" then return valid end
      if mode=="get_identifiers" then return P.list(ids) end
      return result
    end)
  end
  for _,key in ipairs({"substitute","safe_substitute","get_identifiers","is_valid"}) do ns[key] = expand(key) end
  R.need("python/string_formatter")(P,G,H)
end
return M
