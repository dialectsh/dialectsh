-- SPDX-License-Identifier: MIT
-- collections.UserString: a sequence around a str, with all of str's methods.
return function(P,G,H,abc)
  local B,N,m = P.builtins,P.none,P.native_method
  local bind = R.need("python/testargs")(P)
  local ns = {__module__="collections"}
  local cls = P.class("UserString",{abc.Sequence},ns)
  cls.has_dict = true
  G.UserString = cls
  ns.__dict__ = H.call(B.property,P.native(function(a) return P.attribute_dict(a[1]) end))
  local function data(obj) return P.attr(obj,"data") end
  local function plain(x) return P.isinstance(x,cls) and data(x) or x end
  local function wrap(obj,text) return H.call(obj.cls,text) end

  -- name and parameters: * has to be given, @ has to be given and may be a UserString
  local same = [[capitalize|casefold|expandtabs tabsize|lower|lstrip chars|removeprefix @prefix|removesuffix @suffix
    |replace @old @new maxsplit|rstrip chars|strip chars|swapcase|title|upper|zfill *width]]
  local other = [[count @sub start end|encode encoding errors|endswith *suffix start end|find @sub start end
    |format_map *mapping|index @sub start end|isalnum|isalpha|isascii|isdecimal|isdigit|isidentifier|islower|isnumeric
    |isprintable|isspace|istitle|isupper|join *seq|partition *sep|rfind @sub start end|rindex @sub start end
    |rpartition *sep|rsplit sep maxsplit|split sep maxsplit|splitlines keepends|startswith *prefix start end]]
  local defaults = {tabsize=8,maxsplit=-1,chars=N,sep=N,start=0,["end"]=math.maxinteger,keepends=false,
    encoding="utf-8",errors="strict"}
  local function define(spec,wrapped)
    local name,params = spec:match("^([%w_]+)%s*(.-)%s*$")
    local required = select(2,params:gsub("[*@]",""))
    local names = "self "..params:gsub("[*@]","")
    ns[name] = m(function(a,k)
      local o,args = bind(a,k,names,required+1),{}
      for mark,key in params:gmatch("([*@]?)(%w+)") do
        local value = H.optional(o[key],defaults[key])
        if mark == "@" then value = plain(value) end
        if name == "encode" and value == N then value = defaults[key] end
        args[#args+1] = value
      end
      local result = H.method(data(o.self),name,table.unpack(args))
      return wrapped and wrap(o.self,result) or result
    end)
  end
  for spec in same:gmatch("[^|]+") do define(spec,true) end
  for spec in other:gmatch("[^|]+") do define(spec,false) end
  for _,name in ipairs({"center","ljust","rjust","translate"}) do
    ns[name] = m(function(a,k) return wrap(a[1],P.call(P.attr(data(a[1]),name),{table.unpack(a,2)},k)) end)
  end
  ns.format = m(function(a,k) return P.call(P.attr(data(a[1]),"format"),{table.unpack(a,2)},k) end)
  ns.maketrans = B.str.namespace.maketrans

  ns.__init__ = m(function(a,k)
    local o = bind(a,k,"self seq",2)
    P.write_attribute(o.self,"data",H.call(B.str,plain(o.seq)))
    return N
  end)
  ns.__str__ = m(function(a) return data(a[1]) end)
  ns.__repr__ = m(function(a) return P.repr(data(a[1])) end)
  ns.__len__ = m(function(a) return P.length(data(a[1])) end)
  ns.__hash__ = m(function(a) return H.call(B.hash,data(a[1])) end)
  ns.__getnewargs__ = m(function(a) return P.tuple({data(a[1])}) end)
  for _,name in ipairs({"int","float","complex"}) do
    ns["__"..name.."__"] = m(function(a) return H.call(B[name],data(a[1])) end)
  end
  for name,op in pairs({eq="Eq",lt="Lt",le="LtE",gt="Gt",ge="GtE"}) do
    ns["__"..name.."__"] = m(function(a) return P.compare(op,data(a[1]),plain(a[2])) end)
  end
  ns.__contains__ = m(function(a) return P.contains(data(a[1]),plain(a[2])) end)
  ns.__getitem__ = m(function(a) return wrap(a[1],P.get(data(a[1]),a[2])) end)
  local function text(x) return H.call(B.str,x) end
  ns.__add__ = m(function(a) return wrap(a[1],P.bin("Add",data(a[1]),text(a[2]))) end)
  ns.__radd__ = m(function(a) return wrap(a[1],P.bin("Add",text(a[2]),data(a[1]))) end)
  ns.__mul__ = m(function(a) return wrap(a[1],P.bin("Mult",data(a[1]),a[2])) end)
  ns.__rmul__ = ns.__mul__
  ns.__mod__ = m(function(a) return wrap(a[1],P.bin("Mod",data(a[1]),a[2])) end)
  ns.__rmod__ = m(function(a) return wrap(a[1],P.bin("Mod",text(a[2]),a[1])) end)
end
