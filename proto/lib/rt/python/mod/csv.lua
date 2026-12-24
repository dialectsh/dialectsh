-- SPDX-License-Identifier: MIT
-- Python imports csv for dialect registration, record parsing and writing.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local raiseConstructed = helpers.raiseConstructed
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  G.__all__=P.list({"QUOTE_MINIMAL","QUOTE_ALL","QUOTE_NONNUMERIC","QUOTE_NONE","QUOTE_STRINGS",
    "QUOTE_NOTNULL","Error","Dialect","excel","excel_tab","field_size_limit","reader","writer",
    "register_dialect","get_dialect","list_dialects","Sniffer","unregister_dialect","DictReader",
    "DictWriter","unix_dialect"})
  G.Error = P.class("Error",{P.builtins.Exception},{__module__="csv"})
  G.QUOTE_MINIMAL, G.QUOTE_ALL, G.QUOTE_NONNUMERIC, G.QUOTE_NONE = 0, 1, 2, 3
  G.QUOTE_STRINGS, G.QUOTE_NOTNULL = 4, 5
  local known = {delimiter=true, quotechar=true, escapechar=true, doublequote=true, skipinitialspace=true,
    lineterminator=true, quoting=true, strict=true, dialect=true}
  local function char(opts,name,default)
    local v = opts[name]
    if v == nil then return default end
    if v == P.none and name ~= "delimiter" then return v end
    if type(v) ~= "string" then
      local expected=name=="delimiter" and "string" or "string or None"
      P.fail("TypeError",'"'..name..'" must be '..expected..', not '..P.typeof(v).name)
    end
    if utf8.len(v) ~= 1 then
      P.fail("TypeError",'"'..name..'" must be a 1-character string')
    end
    return v
  end
  local function flag(opts,name,default)
    local v = opts[name]
    if v == nil then return default end
    return P.truth(v)
  end
  local registry,names={},{}
  local function raiseCsvError(msg) raiseConstructed(P,H,G.Error,msg) end
  local limit=131072
  G.field_size_limit=P.native(function(a,k)
    if #k>0 or #a>1 then P.bad_call(a, k, 0, 1) end
    local old=limit
    if #a==1 then
      if P.typeof(a[1])~=P.builtins.int then P.fail("TypeError","limit must be an integer") end
      if math.type(a[1])~="integer" then
        P.fail("OverflowError", "Python int too large to convert to C long")
      end
      limit=a[1]
    end
    return old
  end)
  local ns={delimiter=P.none,quotechar=P.none,escapechar=P.none,lineterminator=P.none,quoting=P.none,
    skipinitialspace=false,doublequote=false}
  G.Dialect=H.class("Dialect",ns)
  local function immutable() P.fail("AttributeError","readonly attribute") end
  local function unpicklable() P.fail("TypeError","cannot pickle 'Dialect' instances") end
  local snapshot=P.class("Dialect",{},{__module__="_csv",
    __setattr__=P.native_method(immutable),__delattr__=P.native_method(immutable),
    __reduce__=P.native_method(unpicklable),__reduce_ex__=P.native_method(unpicklable)})
  local function dialect(kw,extra,base)
    local opts = {}
    if base~=nil and H.options(kw).dialect~=nil then P.bad_keyword("dialect",true) end
    base=base or H.options(kw).dialect
    if type(base)=="string" then base=registry[base] or raiseCsvError("unknown dialect") end
    if base and base~=P.none then
      for key in pairs(known) do
        local v=H.get(base,key)
        if v~=P.none or key=="quotechar" or P.isinstance(base,G.Dialect) then opts[key]=v end
      end
    end
    for _,pair in ipairs(kw) do
      if not known[pair[1]] and not (extra and extra[pair[1]]) then
        P.fail("TypeError","this function got an unexpected keyword argument '"..tostring(pair[1]).."'")
      end
      opts[pair[1]] = pair[2]
    end
    local d = {delimiter=char(opts,"delimiter",","), quotechar=char(opts,"quotechar",'"')}
    local ending = H.optional(opts.lineterminator,"\r\n")
    if type(ending) ~= "string" then P.fail("TypeError",'"lineterminator" must be a string') end
    d.lineterminator = ending
    local quoting = H.optional(opts.quoting,0)
    if math.type(quoting) ~= "integer" then P.fail("TypeError",'"quoting" must be an integer') end
    if quoting < 0 or quoting > 5 then P.fail("TypeError",'bad "quoting" value') end
    d.quoting = quoting
    if d.quotechar==P.none then
      if opts.quoting==nil then d.quoting=3
      elseif quoting~=3 then P.fail("TypeError","quotechar must be set if quoting enabled") end
    end
    d.skipinitialspace=flag(opts,"skipinitialspace",false)
    d.doublequote=flag(opts,"doublequote",true)
    d.strict=flag(opts,"strict",false)
    d.escapechar=char(opts,"escapechar",P.none)
    local seen={}
    for _,key in ipairs({"delimiter","escapechar","quotechar"}) do
      local ch=d[key]
      if ch~=P.none then
        if seen[ch] then P.fail("ValueError","bad "..seen[ch].." or "..key.." value") end
        seen[ch]=key
        if ch==" " and key~="delimiter" and d.skipinitialspace then P.fail("ValueError","bad "..key.." value") end
        if ch=="\r" or ch=="\n" or ending:find(ch,1,true) then
          P.fail("ValueError","bad "..key.." value")
        end
      end
    end
    local obj=P.instance(snapshot)
    for key,v in pairs(d) do obj.attrs[key]=v end
    d.obj=obj
    return d,opts
  end
  ns.__init__=P.native_method(function(a,k)
    checkPositional(P, a, k, 1)
    if a[1].cls~=G.Dialect then
      local ok,e=pcall(dialect,{},nil,a[1])
      if not ok then
        if P.is_exception(e) and P.matches(e,P.builtins.TypeError) then raiseCsvError(P.show(e)) end
        error(e,0)
      end
    end
    return P.none
  end)
  local function register(name,d)
    if type(name)~="string" then P.fail("TypeError", "dialect name must be a string") end
    if not registry[name] then names[#names+1]=name end
    registry[name]=d.obj
    return P.none
  end
  register("excel",dialect({}))
  register("excel-tab",dialect({{"delimiter","\t"}}))
  register("unix",dialect({{"lineterminator","\n"},{"quoting",1}}))
  G.excel=P.class("excel",{G.Dialect},registry.excel.attrs)
  G.excel_tab=P.class("excel_tab",{G.excel},{delimiter="\t"})
  G.unix_dialect=P.class("unix_dialect",{G.Dialect},registry.unix.attrs)
  G.register_dialect=P.native(function(a,k)
    if #a>2 or type(a[1])~="string" then
      if #a>2 then P.bad_call(a,nil,1,2) end
      P.fail("TypeError","dialect name must be a string")
    end
    return register(a[1],dialect(k,nil,a[2]))
  end)
  G.list_dialects=P.native(function(a,k)
    checkPositional(P,a,k,0)
    return P.list({table.unpack(names)})
  end)
  G.get_dialect=P.native(function(a,k)
    checkPositional(P,a,k,1)
    return registry[a[1]] or raiseCsvError("unknown dialect")
  end)
  G.unregister_dialect=P.native(function(a,k)
    checkPositional(P,a,k,1)
    if not registry[a[1]] then raiseCsvError("unknown dialect") end
    registry[a[1]]=nil
    for i,name in ipairs(names) do
      if name==a[1] then
        table.remove(names,i)
        break
      end
    end
    return P.none
  end)
  local function header(a)
    local sample=a[2]
    local d=H.method(a[1],"sniff",sample)
    local rows=P.iter(H.call(G.reader,H.method(sample,"splitlines",true),d))
    local first=H.array(rows())
    local types={}
    local function classify(value)
      local ok,result=pcall(H.call,P.builtins.complex,value)
      if ok then return "number" end
      if not P.matches(result,P.builtins.ValueError) then error(result,0) end
      return P.length(value)
    end
    for i=1,20 do
      local row=rows()
      if not row then break end
      if P.length(row)==#first then
        for j,v in ipairs(H.array(row)) do
          local t=classify(v)
          if types[j]==nil then types[j]=t
          elseif types[j]~=t then types[j]=false end
        end
      end
    end
    local score=0
    for i,t in pairs(types) do
      if t then score=score+(t==classify(first[i]) and -1 or 1) end
    end
    return score>0
  end
  local function inspect(sample,sep,quote)
    local start,quoted,doubled=true,false,false
    local fields,expected,quotes,spaces,total=0,nil,0,0,0
    local i=1
    while i<=#sample do
      local ch=sample:match(utf8.charpattern,i)
      i=i+#ch
      if quoted then
        if ch==quote then
          if sample:sub(i,i)==quote then
            doubled=true
            i=i+1
          else
            quoted=false
            quotes=quotes+1
          end
        end
      elseif ch==sep then
        start=true
        fields=fields+1
        total=total+1
        if sample:sub(i,i)==" " then spaces=spaces+1 end
      elseif ch=="\r" or ch=="\n" then
        if fields>0 or not start then
          if expected and fields~=expected then return end
          expected=fields
        end
        fields,start=0,true
      elseif start and ch==quote then
        quoted,start=true,false
      elseif ch~=" " then start=false end
    end
    if total==0 then return end
    if expected and (fields>0 or not start) and fields~=expected and not (sep==" " and start and quotes>0) then return end
    return quotes,doubled,spaces==total
  end
  local function sniff(a,k)
    local o=H.bind(a,k,{"self","sample","delimiters"})
    local sample,choices=o.sample,o.delimiters
    if type(sample)~="string" then
      P.fail("TypeError", "expected string or bytes-like object, got '"..P.type_name(sample).."'")
    end
    if choices==nil or choices==P.none then
      choices=",\t;:| "
      for sep in (sample:match("[^\r\n]+") or ""):gmatch("[%p%z]") do
        if sep~="'" and sep~='"' and not choices:find(sep,1,true) then choices=choices..sep end
      end
    end
    if type(choices)~="string" then P.fail("TypeError", P.must_be("delimiters","str",choices)) end
    local best,score,quote,double,skip
    for sep in choices:gmatch(utf8.charpattern) do
      for _,q in ipairs({'"', "'"}) do
        local n,d,s=inspect(sample,sep,q)
        if n and (not score or n>score) then
          best,score,quote,double,skip=sep,n,q,d,s
        end
      end
    end
    if not best then raiseCsvError("Could not determine delimiter") end
    if score==0 then
      local enclosing=sample:match([[^(['"]).*%1$]])
      if enclosing then quote=enclosing end
    end
    return dialect({{"delimiter",best},{"quotechar",quote},{"doublequote",double},{"skipinitialspace",skip}}).obj
  end
  G.Sniffer=H.class("Sniffer",{has_header=P.native_method(header),sniff=P.native_method(sniff)})
  local function records(source,d,obj)
    obj.attrs.dialect=d.obj
    obj.attrs.line_num=0
    local step = P.iter(source)
    local sep,quote,skip = d.delimiter,d.quoting~=3 and d.quotechar,d.skipinitialspace
    return function()
      local fields,part = {},{}
      local quoted,was,closed,continued=false,false,false,false
      local function finish()
        local v=table.concat(part)
        if not was then
          if v=="" and (d.quoting==4 or d.quoting==5) then v=P.none
          elseif v~="" and (d.quoting==2 or d.quoting==4) then v=H.call(P.builtins.float,v) end
        end
        fields[#fields+1]=v
        part,was,closed={},false,false
      end
      while true do
        local line=step()
        if line==nil then
          if not quoted and not continued then return nil end
          if d.strict then raiseCsvError("unexpected end of data") end
          finish()
          return fields
        end
        obj.attrs.line_num=obj.attrs.line_num+1
        if type(line)~="string" then raiseCsvError("expected text lines") end
        local i=1
        continued=false
        while i<=#line do
          local ch=line:match(utf8.charpattern,i)
          local width=#ch
          continued=false
          if closed and ch~=sep and ch~="\n" and ch~="\r" then
            if d.strict then raiseCsvError("'"..sep.."' expected after '"..quote.."'") end
            closed=false
            part[#part+1]=ch
          elseif ch==d.escapechar then
            local nextch=line:match(utf8.charpattern,i+width)
            continued=not quoted and (not nextch or nextch=="\n" or nextch=="\r")
            part[#part+1]=nextch or "\n"
            width=width+#(nextch or "")
          elseif quoted then
            if ch~=quote then part[#part+1]=ch
            elseif d.doublequote and line:sub(i+width,i+2*width-1)==quote then
              part[#part+1]=quote
              width=2*width
            else quoted,closed=false,d.doublequote end
          elseif skip and ch==" " and not was and #part==0 then
            -- Stay at the start of the field even when the delimiter is a space.
          elseif ch==sep then finish()
          elseif ch=="\r" or ch=="\n" then
            if line:find("[^\r\n]",i) then raiseCsvError("new-line character seen in unquoted field - do you need to open the file with newline=''?") end
            break
          elseif not was and #part==0 and ch==quote then quoted,was=true,true
          elseif was or #part>0 or not skip or ch~=" " then part[#part+1]=ch end
          if #part>0 and #part>limit then raiseCsvError("field larger than field limit ("..limit..")") end
          i = i+width
        end
        if not quoted and not continued then
          if i > 1 or #part>0 or was then finish() end
          return fields
        end
      end
    end
  end
  local Reader=H.class("reader",{
    __iter__=P.native_method(function(a) return a[1] end),
    __next__=P.native_method(function(a)
      local reader=a[1]
      if reader.busy then raiseCsvError("reader is already executing") end
      reader.busy=true
      local ok,row=pcall(reader.record)
      reader.busy=false
      if not ok then error(row,0) end
      if not row then P.fail("StopIteration") end
      return P.list(row)
    end)
  })
  G.reader=P.native(function(a,k)
    if #a<1 or #a>2 then P.bad_call(a, nil, 1, 2) end
    local obj=H.call(Reader)
    obj.record=records(a[1],dialect(k,nil,a[2]),obj)
    return obj
  end)
  local ns = {}
  G.DictReader = H.class("DictReader",ns)
  ns.__init__ = P.native_method(function(a,k)
    local obj = a[1]
    local d,opts = dialect(k,{fieldnames=true, restkey=true, restval=true},a[6])
    obj.record = records(a[2],d,obj)
    obj.restkey = H.optional(a[4],H.optional(opts.restkey,P.none))
    obj.restval = H.optional(a[5],H.optional(opts.restval,P.none))
    local names = a[3] or opts.fieldnames
    if not names or names == P.none then
      local first = obj.record()
      names = first and P.list(first) or P.none
    elseif H.call(P.builtins.iter,names)==names then
      names=H.call(P.builtins.list,names)
    end
    obj.attrs.fieldnames = names
    return P.none
  end)
  ns.__iter__ = P.native_method(function(a) return a[1] end)
  ns.__next__ = P.native_method(function(a)
    local obj = a[1]
    local row = obj.record()
    while row and #row == 0 do row = obj.record() end
    if not row then P.fail("StopIteration") end
    local names = H.array(P.attr(obj,"fieldnames"))
    local result = P.dict()
    for i,name in ipairs(names) do P.set(result,name,row[i] or obj.restval) end
    if #row > #names then P.set(result,obj.restkey,P.list({table.unpack(row,#names+1)})) end
    return result
  end)
  local function number(value)
    local t=P.typeof(value)
    if t==P.builtins.int or t==P.builtins.float or t==P.builtins.bool or t==P.builtins.complex then return true end
    for _,key in ipairs({"__int__","__float__","__index__"}) do
      if P.special_raw(value,key)~=nil then return true end
    end
    return false
  end
  R.need("python/csv_dict_writer")(P,G,H)
  local Writer = H.class("writer",{})
  G.writer = P.native(function(a,k)
    if #a<1 or #a>2 then P.bad_call(a, nil, 1, 2) end
    local d = dialect(k,nil,a[2])
    local ending,sep,quote = d.lineterminator,d.delimiter,d.quotechar
    local mode=d.quoting
    local write=H.get(a[1],"write")
    if not H.call(P.builtins.callable,write) then P.fail("TypeError",'argument 1 must have a "write" method') end
    local function row(values)
      local fields = {}
      local null
      local ok,step=pcall(P.iter,values)
      if not ok then
        if P.matches(step,P.builtins.TypeError) then raiseCsvError("iterable expected, not "..P.typeof(values).name) end
        error(step,0)
      end
      for value in step do
        null=value==P.none
        local s=null and "" or P.payload(P.str_object(value))
        local numeric=mode==2 and number(value)
        local wrap=mode==1 or mode==2 and not numeric or mode==4 and type(P.payload(value))=="string" or mode==5 and not null
        if s=="" and sep==" " and d.skipinitialspace then
          if mode==3 or null and mode>=4 then raiseCsvError("empty field must be quoted") end
          wrap=true
        end
        s=s:gsub(utf8.charpattern,function(c)
          local special=c==sep or c=="\r" or c=="\n" or ending:find(c,1,true)
          if c==d.escapechar or c==quote and not d.doublequote or mode==3 and (special or c==quote) then
            if d.escapechar==P.none then raiseCsvError("need to escape, but no escapechar set") end
            return d.escapechar..c
          end
          if special or c==quote then wrap=true end
          return c==quote and c..c or c
        end)
        fields[#fields+1]=wrap and quote..s..quote or s
      end
      if #fields==1 and fields[1]=="" then
        if mode==3 or null and mode>=4 then raiseCsvError("single empty field record must be quoted") end
        fields[1]=quote..quote
      end
      return H.call(write,table.concat(fields,sep)..ending)
    end
    local obj = H.call(Writer)
    obj.attrs.dialect=d.obj
    local function validate(args,k)
      checkPositional(P, args, k, 1)
    end
    obj.attrs.writerow = P.native(function(args,k)
      validate(args,k)
      return row(args[1])
    end)
    obj.attrs.writerows = P.native(function(args,k)
      validate(args,k)
      for values in P.iter(args[1]) do row(values) end
      return P.none
    end)
    return obj
  end)
end
return M
