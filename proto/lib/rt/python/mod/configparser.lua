-- SPDX-License-Identifier: MIT
-- Python imports configparser for INI sections, option parsing and interpolation.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local defineDictClass = helpers.defineDictClass
local MAX_INTERPOLATION_DEPTH = 10
local trim = R.need("trim")
local raiseConstructed = helpers.raiseConstructed
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N,B,nativeMethod = P.none,P.builtins,P.native_method
  local setup,uncomment,split=R.need("python/config_lines")(P,H)
  G.DEFAULTSECT="DEFAULT"
  G._default_dict=B.dict
  G._UNSET=H.call(B.object)
  G.UNNAMED_SECTION=P.instance(H.class("_UnnamedSection",{
    __repr__=nativeMethod(function() return "<UNNAMED_SECTION>" end)
  }))
  for key in ("Error NoSectionError NoOptionError DuplicateSectionError DuplicateOptionError "..
    "ParsingError MissingSectionHeaderError MultilineContinuationError "..
    "InterpolationError InterpolationMissingOptionError InterpolationSyntaxError InterpolationDepthError"):gmatch("%w+") do
    local base=key:find("^Interpolation") and G.InterpolationError or (key=="MissingSectionHeaderError" or key=="MultilineContinuationError") and G.ParsingError
    G[key]=defineDictClass(P, key,{base or G.Error or B.Exception},{__module__="configparser"})
  end
  for _,name in ipairs({"NoSectionError","NoOptionError","DuplicateSectionError","DuplicateOptionError"}) do
    local ns=G[name].namespace
    local duplicate=name:match("^Duplicate")
    local option=name:match("OptionError$")
    local fields={"self","section"}
    if option then table.insert(fields,duplicate and 3 or 2,"option") end
    if duplicate then
      table.insert(fields,"source")
      table.insert(fields,"lineno")
    end
    ns.__init__=nativeMethod(function(a,k)
      local o=H.bind(a,k,fields)
      if o.section==nil or option and o.option==nil then P.missing_arguments(o,fields,option and 3 or 2) end
      local args={}
      for i=2,#fields do
        local key=fields[i]
        local value=H.optional(o[key],N)
        o.self.attrs[key]=value
        args[i-1]=value
      end
      o.self.args=P.tuple(args)
      local sec=P.repr(o.section)
      local msg
      if duplicate then
        local where=""
        if o.source and o.source~=N then
          where="While reading from "..P.repr(o.source)
          if o.lineno and o.lineno~=N then where=where.." [line "..H.call(B.format,o.lineno,"2").."]" end
          where=where..": "
        end
        local what=option and "option "..P.repr(o.option).." in section " or "section "
        if where=="" then what=what:gsub("^.",string.upper) end
        msg=where..what..sec.." already exists"
      elseif option then msg="No option "..P.repr(o.option).." in section: "..sec
      else msg="No section: "..sec end
      o.self.attrs.message=msg
      return N
    end)
    ns.__str__=nativeMethod(function(a) return a[1].attrs.message end)
    ns.__repr__=ns.__str__
  end
  local parsing_error=R.need("python/config_errors")(P,G,H)
  G.Interpolation=H.class("Interpolation",{})
  G.BasicInterpolation=P.class("BasicInterpolation",{G.Interpolation},{})
  G.ExtendedInterpolation=P.class("ExtendedInterpolation",{G.Interpolation},{})
  local ns,proxy={},{}
  G.RawConfigParser=defineDictClass(P,"RawConfigParser",{},ns)
  G.ConfigParser=defineDictClass(P,"ConfigParser",{G.RawConfigParser},{})
  G.SectionProxy=H.class("SectionProxy",proxy)
  local function section(parser,sectionName)
    return P.lookup(parser.data,sectionName) or P.raise(H.call(G.NoSectionError,sectionName),N)
  end
  local function add(parser,sectionName)
    if P.isinstance(parser,G.ConfigParser) and sectionName~=G.UNNAMED_SECTION and type(P.payload(sectionName))~="string" then
      P.fail("TypeError","section names must be strings")
    end
    if sectionName==parser.default then P.fail("ValueError","Invalid section name: "..P.repr(sectionName)) end
    if P.lookup(parser.data,sectionName) then raiseConstructed(P,H,G.DuplicateSectionError,sectionName) end
    if sectionName==G.UNNAMED_SECTION then
      local ordered=P.dict()
      P.set(ordered,parser.default,P.get(parser.data,parser.default))
      P.set(ordered,sectionName,P.dict())
      P.update(ordered,parser.data)
      parser.data=ordered
    else
      P.set(parser.data,sectionName,P.dict())
    end
    return N
  end
  local function key(parser,optionName) return H.method(parser,"optionxform",optionName) end
  proxy.__repr__=nativeMethod(function(a) return "<Section: "..P.show(a[1].section)..">" end)
  R.need("python/config_mutate")(P,H,ns,proxy,key,section)
  ns.optionxform=nativeMethod(function(a) return H.method(a[2],"lower") end)
  local function store(parser,sectionName,optionName,valueText)
    if P.isinstance(parser,G.ConfigParser) and type(P.payload(optionName))~="string" then
      P.fail("TypeError","option keys must be strings")
    end
    if parser.valueless and (valueText==N or valueText==nil) then
      P.set(section(parser,sectionName),key(parser,optionName),N)
      return N
    end
    if not parser.mark and not P.isinstance(parser,G.ConfigParser) then
      P.set(section(parser,sectionName),key(parser,optionName),H.optional(valueText,N))
      return N
    end
    valueText=P.payload(valueText)
    if type(valueText)~="string" then P.fail("TypeError","option values must be strings") end
    if parser.mark then
      local rest=valueText:gsub(parser.mark=="%" and "%%%%" or "%$%$",""):gsub(parser.pattern,"")
      if rest:find(parser.mark,1,true) then P.fail("ValueError","invalid interpolation syntax in "..P.repr(valueText)) end
    end
    P.set(section(parser,sectionName),key(parser,optionName),valueText)
    return N
  end
  local function loadmap(parser,sectionName,mapping,source)
    if not P.lookup(parser.data,sectionName) then add(parser,sectionName) end
    local seen={}
    P.merge_mapping(mapping,function(optionName,valueText)
      local opt=key(parser,P.show(optionName))
      if parser.strict and seen[opt] then
        raiseConstructed(P,H,G.DuplicateOptionError,sectionName,opt,source or "<dict>")
      end
      seen[opt]=true
      store(parser,sectionName,opt,valueText==N and N or P.show(valueText))
    end)
    return N
  end
  local function converters(obj,parser,sectionName)
    for name in P.iter(parser.attrs.converters) do
      local fn=P.get(parser.attrs.converters,name)
      if fn~=N then
        obj.attrs["get"..name]=P.native(function(a,k)
          local opts=H.options(k)
          local targetSection=sectionName or a[1]
          local optionName=a[sectionName and 1 or 2]
          if not H.method(parser,"has_option",targetSection,optionName) then
            if opts.fallback~=nil then return opts.fallback end
            if sectionName then return H.optional(a[2],N) end
          end
          return H.call(fn,P.call(P.attr(parser,"get"),{targetSection,optionName},k))
        end)
      end
    end
  end
  ns.__init__=nativeMethod(function(a,k)
    local parser,o=a[1],H.options(k)
    if o.interpolation==G._UNSET then o.interpolation=nil end
    if o.interpolation~=nil and o.interpolation~=N and not P.isinstance(o.interpolation,G.Interpolation) then
      P.fail("TypeError","interpolation must be an Interpolation instance or None")
    end
    parser.default=o.default_section or "DEFAULT"
    setup(parser,o)
    parser.attrs.converters=P.dict()
    for _,name in ipairs({"int","float","boolean"}) do P.set(parser.attrs.converters,name,N) end
    if o.converters and o.converters~=G._UNSET then
      P.update(parser.attrs.converters,o.converters)
      converters(parser,parser)
    end
    parser.data=P.dict()
    P.set(parser.data,parser.default,P.dict())
    parser.unnamed=P.truth(H.optional(o.allow_unnamed_section,false))
    parser.valueless=P.truth(H.optional(a[4],H.optional(o.allow_no_value,false)))
    parser.empty_lines=H.enabled(o.empty_lines_in_values)
    parser.strict=H.enabled(o.strict)
    parser.attrs._dict=o.dict_type or B.dict
    parser.mark=nil
    if o.interpolation==nil and P.isinstance(parser,G.ConfigParser)
        or P.isinstance(o.interpolation,G.BasicInterpolation) or P.isinstance(o.interpolation,G.ExtendedInterpolation) then
      parser.mark=o.interpolation and P.isinstance(o.interpolation,G.ExtendedInterpolation) and "$" or "%"
      parser.pattern=parser.mark=="%" and "%%%(([^)]+)%)s" or "%$".."{([^}]+)}"
    end
    local defaults=a[2] or o.defaults
    if defaults and defaults~=N then
      if P.isinstance(parser,G.ConfigParser) then loadmap(parser,parser.default,defaults)
      else
        local mapping=section(parser,parser.default)
        P.merge_mapping(defaults,function(name,value) P.set(mapping,key(parser,name),value) end)
      end
    end
    return N
  end)
  local function parse(parser,text,source)
    local errors=P.list({})
    local offset=0
    local seenSections,seenOptions={},{}
    local blanks=0
    local sectionName,activeOption,indent,lineNumber=nil,nil,0,0
    -- The lines of a value of several lines, joined once.
    local value
    local function finish()
      if value then P.set(section(parser,sectionName),activeOption,table.concat(value)) end
      value=nil
    end
    local function parseOption(trimmedLine,original,newIndent)
      local option,valueText=split(parser,trimmedLine)
      if not option and parser.valueless then option,valueText=trimmedLine,N end
      if not option or option=="" then
        P.push(errors,P.tuple({lineNumber,original}))
        return nil,indent
      end
      local optionName=key(parser,option)
      if seenOptions[optionName] and parser.strict then
        raiseConstructed(P,H,G.DuplicateOptionError,sectionName,optionName,source,lineNumber)
      end
      seenOptions[optionName]=true
      P.set(section(parser,sectionName),optionName,valueText)
      return optionName,newIndent
    end
    for line in (text.."\n"):gmatch("([^\n]*)\n") do
      lineNumber=lineNumber+1
      offset=offset+#line+1
      local original=line..(offset<=#text and "\n" or "")
      local pre,trimmedLine=line:match("^%s*"),trim.both(line)
      trimmedLine=uncomment(parser,trimmedLine)
      local name=trimmedLine and trimmedLine:match("^%[(.+)%]")
      if trimmedLine=="" then
        if parser.empty_lines then blanks=blanks+1
        else
          finish()
          activeOption=nil
        end
      elseif trimmedLine then
        if activeOption and #pre>indent then
          local mapping=section(parser,sectionName)
          if P.get(mapping,activeOption)==N then
            raiseConstructed(P,H,G.MultilineContinuationError,source,lineNumber,original)
          end
          value=value or {P.get(mapping,activeOption)}
          value[#value+1]=("\n"):rep(blanks+1)..trimmedLine
        elseif name then
          finish()
          if seenSections[name] and parser.strict then raiseConstructed(P,H,G.DuplicateSectionError,name,source,lineNumber) end
          if not P.lookup(parser.data,name) then add(parser,name) end
          sectionName,activeOption=name,nil
          seenSections[name]=true
          seenOptions={}
        else
          finish()
          if not sectionName then
            if not parser.unnamed then raiseConstructed(P,H,G.MissingSectionHeaderError,source,lineNumber,original) end
            sectionName=G.UNNAMED_SECTION
            if not P.lookup(parser.data,sectionName) then add(parser,sectionName) end
          end
          activeOption,indent=parseOption(trimmedLine,original,#pre)
        end
        blanks=0
      end
    end
    finish()
    if errors.n>0 then parsing_error(source,errors) end
    return N
  end
  ns.read_string=nativeMethod(function(a,k) return parse(a[1],a[2],a[3] or H.options(k).source or "<string>") end)
  ns.read_dict=nativeMethod(function(a,k)
    local source=a[3] or H.options(k).source
    local seen={}
    P.merge_mapping(a[2],function(sectionName,mapping)
      local name=P.show(sectionName)
      if a[1].strict and seen[name] then raiseConstructed(P,H,G.DuplicateSectionError,name) end
      seen[name]=true
      loadmap(a[1],name,mapping,source)
    end)
    return N
  end)
  ns.read_file=nativeMethod(function(a,k)
    local o=H.bind(a,k,{"self","f","source"})
    if o.f==nil then P.missing_arguments(o, {"f"}, 1) end
    local source=o.source
    if source==nil or source==N then source=H.call(B.getattr,o.f,"name","<???>") end
    local lines={}
    for line in P.iter(o.f) do
      if type(line)~="string" then
        P.fail("TypeError", "'"..P.type_name(line).."' object is not a line of text")
      end
      if #lines>0 and lines[#lines]:sub(-1)~="\n" then table.insert(lines,"\n") end
      table.insert(lines,line)
    end
    return parse(o.self,table.concat(lines),source)
  end)
  ns.read=nativeMethod(function(a,k)
    local o=H.bind(a,k,{"self","filenames","encoding"})
    local files,done=o.filenames,{}
    if files==nil then P.missing_arguments(o,{"self","filenames"},2) end
    local os=P.import_module("os",0)
    if type(files)=="string" or P.kind(files)=="bytes" or H.get(files,"__fspath__")~=N then files=P.list({files}) end
    for item in P.iter(files) do
      local path=H.method(os,"fspath",item)
      local ok,f=pcall(H.call,B.open,H.method(os,"fsdecode",path),"r",-1,H.optional(o.encoding,N))
      if ok then
        local text=H.method(f,"read")
        H.method(f,"close")
        parse(a[1],text,path)
        done[#done+1]=path
      elseif not P.is_exception(f) or not P.matches(f,B.OSError) then error(f,0) end
    end
    return P.list(done)
  end)
  local function raw(parser,sectionName,optionName,overrides)
    local mapping=P.lookup(parser.data,sectionName)
    if not mapping then return nil end
    if overrides.vars and overrides.vars~=N then
      for k in P.iter(overrides.vars) do
        if key(parser,k)==optionName then return P.show(P.get(overrides.vars,k)) end
      end
    end
    local value=P.lookup(mapping,optionName)
    if value~=nil then return value end
    return P.lookup(section(parser,parser.default),optionName)
  end
  local function expand(parser,sectionName,optionName,valueText,overrides,depth)
    if valueText==N then return "" end
    if not valueText:find(parser.mark,1,true) then return valueText end
    if depth>MAX_INTERPOLATION_DEPTH then raiseConstructed(P,H,G.InterpolationDepthError,optionName,sectionName,raw(parser,sectionName,optionName,{})) end
    local i,out=1,{}
    while true do
      local j=valueText:find(parser.mark,i,true)
      if not j then return table.concat(out)..valueText:sub(i) end
      out[#out+1]=valueText:sub(i,j-1)
      if valueText:sub(j+1,j+1)==parser.mark then
        out[#out+1]=parser.mark
        i=j+2
      else
        local ref
        ref,i=valueText:match("^"..parser.pattern.."()",j)
        if not ref then
          local mark=parser.mark
          local open=mark=="%" and "(" or "{"
          local message="bad interpolation variable reference "
          if valueText:sub(j+1,j+1)~=open then
            message=("'"..mark.."' must be followed by '"..mark.."' or '"..open.."', found: ")
          end
          raiseConstructed(P,H,G.InterpolationSyntaxError,optionName,sectionName,message..P.repr(valueText:sub(j)))
        end
        local target,opt
        if parser.mark=="$" then
          if ref:find(":.*:") then
            local message="More than one ':' found: "..P.repr(valueText:sub(i))
            raiseConstructed(P,H,G.InterpolationSyntaxError,optionName,sectionName,message)
          end
          target,opt=ref:match("^([^:]*):([^:]*)$")
        end
        local scope=target and {} or overrides
        target,opt=target or sectionName,key(parser,opt or ref)
        local value=raw(parser,target,opt,scope)
        if not value then
          local missing=H.call(G.InterpolationMissingOptionError,optionName,sectionName,valueText,parser.mark=="%" and opt or ref)
          P.raise(missing,N)
        end
        if parser.mark=="%" then
          out[#out+1]=expand(parser,sectionName,optionName,value,overrides,depth+1)
        else
          out[#out+1]=expand(parser,target,opt,value,{},depth+1)
        end
      end
    end
  end
  local bool={yes=true,on=true,["true"]=true,["1"]=true,no=false,off=false,["false"]=false,["0"]=false}
  local function get(parser,sectionName,optionName,overrides,kind)
    optionName=key(parser,optionName)
    local valueText=raw(parser,sectionName,optionName,overrides)
    if valueText==nil then
      if overrides.fallback~=nil then return overrides.fallback end
      section(parser,sectionName)
      raiseConstructed(P,H,G.NoOptionError,optionName,sectionName)
    end
    if valueText~=N and parser.mark and not P.truth(H.optional(overrides.raw,false)) then valueText=expand(parser,sectionName,optionName,valueText,overrides,1) end
    if kind=="boolean" then
      if bool[valueText:lower()]==nil then P.fail("ValueError","Not a boolean: "..valueText) end
      return bool[valueText:lower()]
    end
    if kind and kind~="" then return H.call(B[kind],valueText) end
    return valueText
  end
  for _,kind in ipairs({"","boolean","float","int"}) do
    ns["get"..kind]=nativeMethod(function(a,k) return get(a[1],a[2],a[3],H.options(k),kind) end)
    proxy["get"..kind]=nativeMethod(function(a,k)
      return get(a[1].parser,a[1].section,a[2],H.options(k,{fallback=H.optional(a[3],N)}),kind)
    end)
  end
  ns.sections=nativeMethod(function(a)
    local names={}
    for sectionName in P.iter(a[1].data) do
      if sectionName~=a[1].default then names[#names+1]=sectionName end
    end
    return P.list(names)
  end)
  ns.defaults=nativeMethod(function(a) return section(a[1],a[1].default) end)
  ns.has_section=nativeMethod(function(a) return a[2]~=a[1].default and P.lookup(a[1].data,a[2])~=nil end)
  ns.has_option=nativeMethod(function(a) return raw(a[1],a[2],key(a[1],a[3]),{})~=nil end)
  ns.add_section=nativeMethod(function(a) return add(a[1],a[2]) end)
  ns.set=nativeMethod(function(a) return store(a[1],a[2],a[3],a[4]) end)
  local function keys(parser,sectionName,first)
    local merged=P.dict()
    local base,own=section(parser,parser.default),section(parser,sectionName)
    P.update(merged,first and base or own)
    P.update(merged,first and own or base)
    return H.method(merged,"keys")
  end
  ns.options=nativeMethod(function(a) return H.call(B.list,keys(a[1],a[2],false)) end)
  ns.items=nativeMethod(function(a,k)
    local result={}
    local o=H.options(k)
    if a[3]~=nil then o.raw=a[3] end
    if a[4]~=nil then o.vars=a[4] end
    if not a[2] then
      for sectionName in P.iter(a[1].data) do result[#result+1]=P.tuple({sectionName,P.get(a[1],sectionName)}) end
    else
      for optionName in P.iter(keys(a[1],a[2],true)) do
        result[#result+1]=P.tuple({optionName,get(a[1],a[2],optionName,o)})
      end
    end
    return P.list(result)
  end)
  ns.write=nativeMethod(function(a,k)
    if #a>3 or #k>1 or #k==1 and (#a>2 or k[1][1]~="space_around_delimiters") then
      if #a>3 then P.bad_call(a,nil,2,3) end
      P.bad_keyword(k[1][1],k[1][1]=="space_around_delimiters")
    end
    local sep=a[1].delimiters[1]
    if H.enabled(H.optional(a[3],H.options(k).space_around_delimiters)) then sep=" "..sep.." " end
    for sectionName in P.iter(a[1].data) do
      local mapping=section(a[1],sectionName)
      if sectionName~=a[1].default or P.truth(mapping) then
        if sectionName~=G.UNNAMED_SECTION then H.method(a[2],"write","["..sectionName.."]\n") end
        for optionName in P.iter(mapping) do
          local value=P.get(mapping,optionName)
          local suffix=""
          if value~=N or not a[1].valueless then
            suffix=sep..P.show(value):gsub("\r\n?","\n"):gsub("\n","\n\t")
          end
          H.method(a[2],"write",optionName..suffix.."\n")
        end
        H.method(a[2],"write","\n")
      end
    end
    return N
  end)
  ns.__len__=nativeMethod(function(a) return P.length(a[1].data) end)
  ns.keys=nativeMethod(function(a,k)
    H.bind(a,k,{"self"})
    return H.method(a[1].data,"keys")
  end)
  local values=H.class("ValuesView",{
    __len__=nativeMethod(function(a) return P.length(a[1].mapping) end),
    __iter__=nativeMethod(function(a)
      local result={}
      local mapping=a[1].mapping
      for key in P.iter(mapping) do result[#result+1]=P.get(mapping,key) end
      return H.call(B.iter,P.list(result))
    end)
  })
  ns.values=nativeMethod(function(a,k)
    H.bind(a,k,{"self"})
    local view=P.instance(values)
    view.mapping=a[1]
    return view
  end)
  proxy.values=ns.values
  ns.__contains__=nativeMethod(function(a) return P.lookup(a[1].data,a[2])~=nil end)
  ns.__iter__=nativeMethod(function(a) return H.call(B.iter,a[1].data) end)
  ns.__getitem__=nativeMethod(function(a)
    if not P.lookup(a[1].data,a[2]) then P.fail("KeyError",a[2]) end
    local obj=H.call(G.SectionProxy)
    converters(obj,a[1],a[2])
    obj.parser,obj.section=a[1],a[2]
    return obj
  end)
  ns.popitem=nativeMethod(function(a,k)
    checkPositional(P, a, k, 1)
    local parser=a[1]
    for sectionName in P.iter(parser.data) do
      if sectionName~=parser.default then
        local obj=P.get(parser,sectionName)
        P.delete(parser.data,sectionName)
        return P.tuple({sectionName,obj})
      end
    end
    P.fail("KeyError")
  end)
  ns.__setitem__=nativeMethod(function(a)
    local parser,sectionName,mapping=table.unpack(a)
    if P.isinstance(mapping,G.SectionProxy) and mapping.parser==parser and mapping.section==sectionName then return N end
    local old=P.lookup(parser.data,sectionName)
    if old then H.method(old,"clear") end
    return loadmap(parser,sectionName,mapping)
  end)
  proxy.parser=H.call(B.property,P.native(function(a) return a[1].parser end))
  proxy.name=H.call(B.property,P.native(function(a) return a[1].section end))
  proxy.__getitem__=nativeMethod(function(a)
    local parser,sectionName=a[1].parser,a[1].section
    if raw(parser,sectionName,key(parser,a[2]),{})==nil then P.fail("KeyError",a[2]) end
    return get(parser,sectionName,a[2],{})
  end)
  proxy.__setitem__=nativeMethod(function(a) return store(a[1].parser,a[1].section,a[2],a[3]) end)
  proxy.keys=nativeMethod(function(a) return keys(a[1].parser,a[1].section,false) end)
  proxy.__len__=nativeMethod(function(a) return P.length(H.method(a[1],"keys")) end)
  proxy.__contains__=nativeMethod(function(a) return H.method(a[1].parser,"has_option",a[1].section,a[2]) end)
  proxy.items=nativeMethod(function(a)
    local proxyInstance=a[1]
    local result={}
    for optionName in P.iter(H.method(proxyInstance,"keys")) do result[#result+1]=P.tuple({optionName,P.get(proxyInstance,optionName)}) end
    return P.list(result)
  end)
  proxy.__iter__=nativeMethod(function(a) return H.call(B.iter,H.method(a[1],"keys")) end)
end
return M
