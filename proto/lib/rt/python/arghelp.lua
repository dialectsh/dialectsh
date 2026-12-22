-- SPDX-License-Identifier: MIT
-- Render help and usage text for argparse.
local function length(s) return utf8.len(s,1,-1,true) or #s end
local function spaces(n) return (" "):rep(n) end
local function words(s)
  local parts = {}
  for w in s:gmatch("%S+") do table.insert(parts,w) end
  return parts
end
local function wrap(parts,width,indent)
  local lines,line = {},""
  for _,part in ipairs(parts) do
    if line == "" then line = part
    elseif length(line)+1+length(part) > width then
      table.insert(lines,line)
      line = part
    else line = line.." "..part end
  end
  table.insert(lines,line)
  return table.concat(lines,"\n"..spaces(indent))
end

local function setup(P,G,H)
  local N,get = P.none,P.read_attribute
  local function choices(d,sep)
    local names = {}
    for c in P.iter(d.choices) do table.insert(names,P.str_object(c)) end
    return table.concat(names,sep)
  end
  local function meta(d,fmt)
    if d.metavar then return d.metavar end
    if d.choices then return "{"..choices(d,",").."}" end
    if fmt == G.MetavarTypeHelpFormatter then return P.attr(d.type or N,"__name__") end
    return d.pos and d.dest or d.dest:upper()
  end
  local function arguments(d,fmt)
    local n,v = d.nargs,meta(d,fmt)
    local tuple = P.kind(v) == "tuple" and H.array(v)
    if tuple then v = tuple[1] end
    if d.children or n == G.PARSER then return v.." ..." end
    if n == "..." then return "..." end
    if n == "?" then return "["..v.."]" end
    if n == "*" then
      if tuple and tuple[2] then return "["..v.." ["..tuple[2].." ...]]" end
      return "["..v.." ...]"
    end
    if n == "+" then return v.." ["..(tuple and tuple[2] or v).." ...]" end
    if tuple then return table.concat(tuple," ") end
    if n then return ((" "..v):rep(n)):sub(2) end
    return v
  end
  local function token(d,full,fmt)
    if d.pos then
      if not full then return arguments(d,fmt) end
      local v=meta(d,fmt)
      if P.kind(v)=="tuple" then
        return table.concat(v.data," ")
      end
      return v
    end
    local name = d.names[1]
    if full then name = table.concat(d.names,", ")
    elseif d.boolean then name = table.concat(d.names," | ") end
    if d.nargs ~= 0 then name = name.." "..arguments(d,fmt) end
    return name
  end
  local function groupPositions(actions)
    local positions,count = {},0
    for _,positional in ipairs({false,true}) do
      for _,d in ipairs(actions) do
        if (not not d.pos) == positional then
          count = count+1
          positions[d] = count
        end
      end
    end
    return positions
  end
  local function contiguous(group,positions)
    for i,d in ipairs(group) do
      if positions[d] ~= positions[group[1]]+i-1 then return false end
    end
    return true
  end
  local function usage(p,width,prefix)
    local prog = get(p,"prog")
    local custom = get(p,"usage")
    if not prefix and custom ~= N then
      if custom == G.SUPPRESS then return "" end
      return "usage: "..custom:gsub("%%%(prog%)s",prog)
    end
    local fmt = get(p,"formatter_class")
    for _,group in ipairs(p.groups) do
      if #group==0 then P.fail("ValueError","empty group") end
    end
    local positions = groupPositions(p.actions)
    local opts,pos,done = {},{},{}
    for _,d in ipairs(p.actions) do
      if d.help ~= G.SUPPRESS and (not prefix or d.pos) then
        local dest = d.pos and pos or opts
        local g = d.mutex
        if not g or not contiguous(g,positions) then
          local part = token(d,false,fmt)
          if not d.pos and not P.truth(P.attr(d.object,"required")) then part = "["..part.."]" end
          table.insert(dest,part)
        elseif not done[g] then
          done[g] = true
          local members = {}
          for _,a in ipairs(g) do
            if a.help ~= G.SUPPRESS then
              local part = token(a,false,fmt)
              if a.pos and (a.nargs == "?" or a.nargs == "*") then part = part:sub(2,-2) end
              table.insert(members,part)
            end
          end
          local left,right = "[","]"
          if g.required then
            if #members == 1 then left,right = "","" else left,right = "(",")" end
          end
          for i,part in ipairs(members) do
            table.insert(dest,(i == 1 and left or "")..part..(i == #members and right or " |"))
          end
        end
      end
    end
    local line = prog
    if #opts > 0 then line = line.." "..table.concat(opts," ") end
    if #pos > 0 then line = line.." "..table.concat(pos," ") end
    if prefix then return line end
    if length(line)+7 <= width then return "usage: "..line end
    local indent = length(prog)+8
    local first = "usage: "..prog
    if indent-1 > width*0.75 then
      indent = 7
      first = first.."\n"..spaces(indent)
      if length(line)-length(prog)-1 <= width-indent then
        return first..line:sub(#prog+2)
      end
    else first = first.." " end
    local result = {}
    if #opts > 0 then table.insert(result,wrap(opts,width-indent,indent)) end
    if #pos > 0 then table.insert(result,wrap(pos,width-indent,indent)) end
    return first..table.concat(result,"\n"..spaces(indent))
  end
  local function expand(text,prog,d)
    return (text:gsub("%%(%b())s",function(key)
      local k = key:sub(2,-2)
      if k == "prog" then return prog end
      if k == "choices" and d.choices then return choices(d,", ") end
      if k == "type" and d.type then return H.get(d.type,"__name__") end
      local v = d[k]
      if v == nil then v = N end
      return P.str_object(v)
    end):gsub("%%%%","%%"))
  end
  return function(p,kind)
    local osmod = P.import_name("os",nil,0)
    local cols = tonumber(H.method(osmod,"getenv","COLUMNS","80")) or 80
    local width = cols > 0 and math.floor(cols)-2 or 78
    local u = usage(p,width,kind == "prefix")
    if kind == "prefix" then return u end
    if kind == "usage" then return u == "" and "" or u.."\n" end
    local fmt,prog = get(p,"formatter_class"),get(p,"prog")
    local raw = fmt == G.RawTextHelpFormatter
    local blocks,sections,max = {},{},0
    local function block(s)
      if s and s ~= "" then table.insert(blocks,s) end
    end
    local function description(s,pad)
      if s and s ~= N and s ~= G.SUPPRESS then
        s = expand(s,prog,{})
        if raw or fmt == G.RawDescriptionHelpFormatter then
          s = s:gsub("\n$","")
          return spaces(pad)..s:gsub("\n","\n"..spaces(pad))
        end
        return spaces(pad)..wrap(words(s),width-pad,pad)
      end
    end
    block(u)
    block(description(get(p,"description"),0))
    for _,s in ipairs(p.sections) do
      local rows = {title=s.title,desc=description(s.description,2)}
      local function row(name,help,pad)
        max = math.max(max,length(name)+pad)
        table.insert(rows,{spaces(pad)..name,help})
      end
      for _,d in ipairs(s) do
        if d.help ~= G.SUPPRESS then
          local help = d.help
          if help and help ~= "" then
            if fmt == G.ArgumentDefaultsHelpFormatter and not help:find("%%%(default%)") and d.default ~= G.SUPPRESS
                and not P.truth(P.attr(d.object,"required")) then
              help = help.." (default: %(default)s)"
            end
            help = expand(help,prog,d)
          end
          row(token(d,true,fmt),help,2)
          for _,r in ipairs(d.rows or {}) do row(r[1],r[2],4) end
        end
      end
      table.insert(sections,rows)
    end
    local col = math.min(max+2,24,math.max(4,width-20))
    for _,rows in ipairs(sections) do
      if #rows > 0 or rows.desc then
        local lines = {}
        if rows.title and rows.title ~= N and rows.title ~= G.SUPPRESS then table.insert(lines,rows.title..":") end
        if rows.desc then table.insert(lines,rows.desc..(#rows > 0 and "\n" or "")) end
        for _,r in ipairs(rows) do
          local line,help = r[1],r[2]
          if help and help:find("%S") then
            local gap = col-length(line)
            local pad = gap < 2 and "\n"..spaces(col) or spaces(gap)
            if raw then help = help:gsub("\n","\n"..spaces(col))
            else help = wrap(words(help),math.max(width-col,11),col) end
            line = line..pad..help
          end
          table.insert(lines,line)
        end
        block(table.concat(lines,"\n"))
      end
    end
    block(description(get(p,"epilog"),0))
    return table.concat(blocks,"\n\n").."\n"
  end
end
return setup
