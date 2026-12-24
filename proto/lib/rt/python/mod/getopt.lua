-- SPDX-License-Identifier: MIT
-- Python imports getopt for short and long command line option parsing.
local defineDictClass = R.need("python/mod/native-helpers").defineDictClass
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,nativeMethod = P.builtins,P.native_method
  G.GetoptError=defineDictClass(P, "GetoptError",{B.Exception},{})
  G.error=G.GetoptError
  local function raiseOptionError(opt,msg)
    local e=H.call(G.error,msg)
    P.setattr(e,"opt",opt)
    P.setattr(e,"msg",msg)
    P.raise(e)
  end
  G.error.namespace.__str__=nativeMethod(function(a) return P.get(P.attr(a[1],"args"),0) end)
  local function short_option(c,short)
    local p=short:find(c,1,true)
    if not p or c==":" then raiseOptionError(c,"option -"..c.." not recognized") end
    return short:sub(p+1,p+1)==":"
  end
  local function long_option(key,long)
    local match
    for _,s in ipairs(long) do
      if s==key or s==key.."=" then
        match=s
        break
      end
      if s:sub(1,#key)==key then
        if match~=nil then match=false else match=s end
      end
    end
    if match==false then raiseOptionError(key,"option --"..key.." not a unique prefix") end
    if not match then raiseOptionError(key,"option --"..key.." not recognized") end
    local name=match:gsub("=$","")
    return match~=name,name
  end
  local bindOptions=R.need("python/testargs")(P)
  G.short_has_arg=P.native(function(a,k)
    local o=bindOptions(a,k,"opt shortopts",2)
    return short_option(o.opt,o.shortopts)
  end)
  G.long_has_args=P.native(function(a,k)
    local o=bindOptions(a,k,"opt longopts",2)
    return P.tuple({long_option(o.opt,H.array(o.longopts))})
  end)
  local function parser(gnu,one)
    return P.native(function(a,k)
      local args,short,long,output
      if one then
        local o=bindOptions(a,k,one=="-" and "opts optstring shortopts args" or "opts opt longopts args",4)
        args,output=H.array(o.args),o.opts
        table.insert(args,1,one..(o.optstring or o.opt))
        short,long=o.shortopts or "",o.longopts or P.list({})
      else
        local o=bindOptions(a,k,"args shortopts longopts",2)
        args,short,long=H.array(o.args),o.shortopts,o.longopts or P.list({})
      end
      if type(short)~="string" then
        P.fail("TypeError", "argument of type '"..P.type_name(short).."' is not iterable")
      end
      long=type(long)=="string" and {long} or H.array(long)
      local mixed=gnu
      if short:sub(1,1)=="+" or P.truth(H.method(P.import_module("os",0),"getenv","POSIXLY_CORRECT")) then mixed=false end
      local opts,rest,i={}, {},1
      local function take(name,stem)
        if i>#args then raiseOptionError(name,"option "..stem..name.." requires argument") end
        i=i+1
        return args[i-1]
      end
      local function add(name,v) opts[#opts+1]=P.tuple({name,v}) end
      while i<=#args do
        local x=args[i]
        i=i+1
        if type(x)~="string" then P.fail("TypeError", "'"..P.type_name(x).."' object is not an option") end
        if x=="--" then break end
        if x:sub(1,2)=="--" then
          local key,eq,v=x:match("^%-%-([^=]*)(=?)(.*)$")
          local required,name=long_option(key,long)
          if required and eq=="" then v=take(name,"--")
          elseif not required and eq~="" then raiseOptionError(name,"option --"..name.." must not have an argument") end
          add("--"..name,v)
        elseif x:sub(1,1)=="-" and #x>1 then
          for j=2,#x do
            local c=x:sub(j,j)
            if short_option(c,short) then
              add("-"..c,j<#x and x:sub(j+1) or take(c,"-"))
              break
            end
            add("-"..c,"")
          end
        elseif mixed then rest[#rest+1]=x
        else
          i=i-1
          break
        end
        if one then break end
      end
      for j=i,#args do rest[#rest+1]=args[j] end
      if output then
        H.method(output,"extend",P.list(opts))
        return P.tuple({output,P.list(rest)})
      end
      return P.tuple({P.list(opts),P.list(rest)})
    end)
  end
  G.do_shorts=parser(false,"-")
  G.do_longs=parser(false,"--")
  G.getopt=parser(false)
  G.gnu_getopt=parser(true)
end
return M
