-- SPDX-License-Identifier: MIT
-- Build configparser exceptions and diagnostics.
return function(P,G,H)
  local m=P.native_method
  local base=G.Error.namespace
  base.__init__=m(function(a,k)
    local o=H.bind(a,k,{"self","msg"})
    if o.msg==nil then P.missing_arguments(o, {"msg"}, 1) end
    o.self.attrs.message=o.msg
    o.self.args=P.tuple({o.msg})
    return P.none
  end)
  base.__str__=m(function(a) return a[1].attrs.message end)
  base.__repr__=base.__str__
  base.__reduce_ex__=m(function(a)
    local e=a[1]
    local state=P.dict()
    for key,v in pairs(e.attrs) do P.set(state,key,v) end
    return P.tuple({P.typeof(e),e.args,state})
  end)
  base.__setstate__=m(function(a)
    for key in P.iter(a[2]) do a[1].attrs[key]=P.get(a[2],key) end
    return P.none
  end)
  local parsing=G.ParsingError.namespace
  parsing.__init__=m(function(a,k)
    local o=H.bind(a,k,{"self","source"})
    if o.source==nil then P.missing_arguments(o, {"source"}, 1) end
    local d=o.self.attrs
    d.source,d.errors=o.source,P.list({})
    d.message="Source contains parsing errors: "..P.repr(o.source)
    o.self.args=P.tuple({o.source})
    return P.none
  end)
  local function line(n,text)
    return string.format("\n\t[line %2d]: %s",n,P.repr(text))
  end
  parsing.append=m(function(a,k)
    local o=H.bind(a,k,{"self","lineno","line"})
    if o.lineno==nil or o.line==nil then P.missing_arguments(o, {"lineno", "line"}, 2) end
    local d=o.self.attrs
    d.message=d.message..line(P.index(o.lineno),o.line)
    P.push(d.errors,P.tuple({o.lineno,o.line}))
    return P.none
  end)
  local function lineError(title)
    return m(function(a,k)
      local o=H.bind(a,k,{"self","filename","lineno","line"})
      if o.filename==nil or o.lineno==nil or o.line==nil then P.missing_arguments(o, {"filename", "lineno", "line"}, 3) end
      local d=o.self.attrs
      d.source,d.lineno,d.line=o.filename,o.lineno,o.line
      d.message=title.."\nfile: "..P.repr(o.filename)..", line: "..P.show(o.lineno).."\n"..P.repr(o.line)
      o.self.args=P.tuple({o.filename,o.lineno,o.line})
      return P.none
    end)
  end
  G.MissingSectionHeaderError.namespace.__init__=lineError("File contains no section headers.")
  G.MultilineContinuationError.namespace.__init__=lineError("Key without value continued with an indented line.")
  local function interpolation(cls,fields,kind)
    cls.namespace.__init__=m(function(a,k)
      local o=H.bind(a,k,fields)
      local args={}
      for i=2,#fields do
        if o[fields[i]]==nil then P.missing_arguments(o,fields,#fields) end
        args[i-1]=o[fields[i]]
      end
      local d=o.self.attrs
      d.option,d.section=o.option,o.section
      o.self.args=P.tuple(args)
      local where="option "..P.repr(o.option).." in section "..P.repr(o.section).." contains an interpolation key"
      if kind=="missing" then
        d.reference=o.reference
        d.message="Bad value substitution: "..where.." "..P.repr(o.reference).." which is not a valid option name. Raw value: "..P.repr(o.rawval)
      elseif kind=="depth" then
        d.message="Recursion limit exceeded in value substitution: "..where.." which cannot be substituted in 10 steps. Raw value: "..P.repr(o.rawval)
      else d.message=o.msg end
      return P.none
    end)
  end
  interpolation(G.InterpolationError,{"self","option","section","msg"})
  interpolation(G.InterpolationMissingOptionError,{"self","option","section","rawval","reference"},"missing")
  interpolation(G.InterpolationDepthError,{"self","option","section","rawval"},"depth")
  return function(source,errors)
    local e=H.call(G.ParsingError,source)
    local parts={e.attrs.message}
    for pair in P.iter(errors) do parts[#parts+1]=line(pair.data[1],pair.data[2]) end
    e.attrs.source,e.attrs.errors=source,errors
    e.attrs.message=table.concat(parts)
    P.raise(e)
  end
end
