-- SPDX-License-Identifier: MIT
-- Python imports pprint for recursive formatting of nested containers.
local checkPositional = R.need("python/mod/native-helpers").checkPositional
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local B,N = P.builtins,P.none
  local function length(s) return utf8.len(s,1,-1,true) end
  local function spaces(n) return string.rep(" ",n) end
  local function wrap(text,col,extra,width)
    local prefix,suffix = "",""
    if col == 0 then
      col,extra = 1,extra+1
      prefix,suffix = "(",")"
    end
    local lines,part = {},""
    local function flush()
      lines[#lines+1] = P.repr(part)
      part = ""
    end
    local consumed=0
    for line in P.iter(H.method(text,"splitlines",true)) do
      for word in line:gmatch("%S*%s*") do
        if word ~= "" then
          consumed=consumed+#word
          local tail=consumed==#text and extra or 0
          if part ~= "" and length(P.repr(part..word))+col+tail > width then flush() end
          part = part..word
        end
      end
      if part ~= "" then flush() end
    end
    if #lines < 2 then return P.repr(text) end
    return prefix..table.concat(lines,"\n"..spaces(col))..suffix
  end
  local function wrap_bytes(raw,array,col,extra,width)
    local prefix,suffix="",""
    if array then prefix,suffix="bytearray(",")"
    elseif col==0 then prefix,suffix="(",")" end
    col=col+#prefix
    extra=extra+#suffix
    local lines,part={},""
    local function literal(s) return P.repr(P.bytes(s)) end
    for i=1,#raw,4 do
      local group=raw:sub(i,i+3)
      local tail=i+3>=#raw and extra or 0
      if #part>0 and col+#literal(part..group)+tail>width then
        lines[#lines+1]=literal(part)
        part=group
      else part=part..group end
    end
    lines[#lines+1]=literal(part)
    return prefix..table.concat(lines,"\n"..spaces(col))..suffix
  end
  local expand=R.need("python/pprint_objects")(P,H)
  local function format(value,opts,context,initial)
    local width,indent = opts.width or 80,opts.indent or 1
    if width == 0 or indent < 0 then
      P.fail("ValueError", width==0 and "width must be != 0" or "indent must be >= 0")
    end
    local active,recursive,readable = {},false,true
    local printer=opts.printer
    local custom=printer and P.special_raw(printer,"format")~=G.PrettyPrinter.namespace.format
    local function override(v,level)
      local seen=context and H.call(B.dict,context) or P.dict()
      for obj in pairs(active) do P.set(seen,H.call(B.id,obj),1) end
      local result=H.method(printer,"format",v,seen,opts.depth or N,level)
      local text,ok,cycle=table.unpack(H.array(result))
      if not P.truth(ok) then readable=false end
      if P.truth(cycle) then recursive=true end
      return text
    end
    local function render(v,col,extra,level,ordered)
      if custom and level~=initial then
        local text=override(v,level)
        if not col or col+length(text)+extra<=width then return text end
      end
      local t = P.kind(v)
      if active[v] and t=="instance" then return "..." end
      local constructor
      if t=="instance" and v.storage then
        local slot=P.special_raw(v,"__repr__")
        if P.kind(slot)=="native" and slot.storage_repr then
          local tag=P.kind(v.storage)
          if tag=="set" or tag=="frozenset" then constructor=v.cls.name end
          if constructor or tag=="list" or tag=="dict" or tag=="tuple" then
            if v.storage.n==0 then return P.repr(v) end
            v,t=v.storage,tag
          end
        end
      end
      if t=="instance" and col then
        local collections=P.lookup(P.modules,"collections")
        if collections and collections~=N then
          for _,name in ipairs({"UserList","UserDict","UserString"}) do
            if v.cls==H.get(collections,name) and col+extra+length(P.repr(v))>width then
              local data=P.attr(v,"data")
              if data~=v then return render(data,col,extra,level) end
            end
          end
        end
      end
      local dict,tuple,set = t=="dict",t=="tuple",t=="set" or t=="frozenset"
      if not dict and not tuple and not set and t ~= "list" then
        if P.truth(H.optional(opts.underscore_numbers,false)) and P.typeof(v)==B.int then
          return H.call(B.format,v,"_")
        end
        local text = P.repr(v)
        if t=="instance" and col and col+extra+length(text)>width then
          active[v]=true
          local result=expand(v,col,extra,level,render)
          active[v]=nil
          if result then return result end
        end
        if (t=="bytes" or t=="bytearray") and col and col+extra+#text>width then
          local raw=P.buffer(v)
          if #raw>4 then return wrap_bytes(raw,t=="bytearray",col,extra,width) end
        end
        if text:sub(1,1)=="<" then readable=false end
        if t == "string" and col and col+extra+length(text)>width then return wrap(v,col,extra,width) end
        return text
      end
      if active[v] or context and P.has(context,H.call(B.id,v)) then
        recursive,readable=true,false
        return "<Recursion on "..t.." with id="..P.show(H.call(B.id,v))..">" end
      if v.n == 0 then return P.repr(v) end
      local left,right = "{","}"
      if set then
        local text=P.repr(v)
        if constructor then
          if t=="frozenset" then text=text:sub(11,-2) end
          text=constructor.."("..text..")"
        end
        if not col or col+extra+length(text)<=width then return text end
        if constructor or t=="frozenset" then
          left,right=(constructor or t).."({","})"
        end
      end
      if tuple then left,right = "(",v.n == 1 and ",)" or ")"
      elseif t == "list" then left,right = "[","]" end
      if opts.depth and opts.depth ~= N and level >= opts.depth then return left.."..."..right end
      active[v] = true
      local items = H.array(v)
      if (dict and not ordered and H.enabled(opts.sort_dicts)) or set then
        local ok,result = pcall(H.call,B.sorted,P.list(items))
        if ok then items = result.data
        elseif P.is_exception(result) and P.matches(result,B.TypeError) then
          table.sort(items,function(x,y)
            local a,b = P.typeof(x).name,P.typeof(y).name
            if a ~= b then return a < b end
            return P.repr(x)<P.repr(y)
          end)
        else error(result,0) end
      end
      local parts,labels,values = {},{},{}
      for i,x in ipairs(items) do
        local label = ""
        if dict then
          label = (custom and override(x,level+1) or P.repr(x))..": "
          x = P.get(v,x)
        end
        labels[i],values[i] = label,x
        parts[i] = label..render(x,nil,0,level+1)
      end
      local text = left..table.concat(parts,", ")..right
      if col and col+extra+length(text)>width then
        local start = col+indent+length(left)-1
        local compact=not dict and not set and P.truth(opts.compact or false)
        local lines={}
        for i,x in ipairs(values) do
          local label = labels[i]
          local tail = i == #values and extra+#right or 1
          local item=label..render(x,start+length(label),tail,level+1)
          local previous=lines[#lines]
          if compact and previous and not (previous..item):find("\n") and
              start+length(previous)+2+length(item)+tail+(i==#values and 1 or 0)<=width then
            lines[#lines]=previous..", "..item
          else lines[#lines+1]=item end
        end
        text = left..spaces(math.max(0,indent-1))..table.concat(lines,",\n"..spaces(start))..right
      end
      active[v] = nil
      return text
    end
    local text=render(value,0,0,initial or 0)
    return text,readable,recursive
  end
  local function options(a,k,printer,stream)
    local names={"object","indent","width","depth"}
    if stream then table.insert(names,2,"stream")
    elseif printer then table.insert(names,"stream") end
    local opts=H.bind(a,k,names,{compact=true,sort_dicts=true,underscore_numbers=true})
    if opts.object==nil then P.missing_arguments(opts, {"object"}, 1) end
    opts.indent=P.index(H.optional(opts.indent,1))
    opts.width=P.index(H.optional(opts.width,80))
    if opts.indent<0 or opts.width==0 then
      P.fail("ValueError", opts.indent<0 and "indent must be >= 0" or "width must be != 0")
    end
    if opts.depth~=nil and opts.depth~=N and P.index(opts.depth)<=0 then
      P.fail("ValueError", "depth must be > 0")
    end
    return opts
  end
  local function output(obj,opts)
    local file = opts.stream
    if not file or file == N then file = P.attr(P.import_module("sys",0),"stdout") end
    if file==N then return N end
    H.method(file,"write",format(obj,opts).."\n")
    return N
  end
  G.pformat = P.native(function(a,k)
    local o=options(a,k,false,false)
    return (format(o.object,o))
  end)
  G.pprint = P.native(function(a,k)
    local o=options(a,k,false,true)
    return output(o.object,o)
  end)
  G.pp = P.native(function(a,k)
    local opts = options(a,k,false,true)
    if opts.sort_dicts == nil then opts.sort_dicts = false end
    return output(opts.object,opts)
  end)
  local function inspect(key,value)
    local text,readable,recursive=format(value,{width=math.maxinteger})
    if key=="isrecursive" then return recursive end
    if key=="isreadable" then return readable end
    return text
  end
  for _,key in ipairs({"isrecursive","isreadable","saferepr"}) do
    G[key]=P.native(function(a,k)
      checkPositional(P, a, k, 1)
      return inspect(key,a[1])
    end)
  end
  local nativeMethod = P.native_method
  G.PrettyPrinter = H.class("PrettyPrinter",{
    __init__=nativeMethod(function(a,k)
      a[1].opts = options(a,k,true,false)
      a[1].opts.printer=a[1]
      a[1].opts.object=nil
      return N
    end),
    format=nativeMethod(function(a,k)
      checkPositional(P,a,k,5)
      local opts={width=math.maxinteger,depth=a[4],printer=a[1],
        sort_dicts=a[1].opts.sort_dicts,underscore_numbers=a[1].opts.underscore_numbers}
      return P.tuple({format(a[2],opts,a[3],P.index(a[5]))})
    end),
    isrecursive=nativeMethod(function(a) return inspect("isrecursive",a[2]) end),
    isreadable=nativeMethod(function(a) return inspect("isreadable",a[2]) end),
    pformat=nativeMethod(function(a) return (format(a[2],a[1].opts)) end),
    pprint=nativeMethod(function(a) return output(a[2],a[1].opts) end)
  })
end
return M
