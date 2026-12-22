-- SPDX-License-Identifier: MIT
-- Node address parsing for uuid. Automatic interface discovery stays disabled.
return function(P,G,H)
  local bind=R.need("python/testargs")(P)
  local N,B=P.none,P.builtins
  local call,method=H.call,H.method
  local module=P.lookup(P.modules,"uuid")
  local function attr(key) return P.attr(module,key) end
  G._node=N
  G._MAC_DELIM=P.bytes(":")
  G._MAC_OMITS_LEADING_ZEROES=false
  local function parse(address)
    local sep=P.buffer(attr("_MAC_DELIM"))
    local short=P.truth(attr("_MAC_OMITS_LEADING_ZEROES"))
    local start,value=1,0
    for i=1,6 do
      local pos=address:find(sep,start,true)
      if (pos==nil)~=(i==6) then return N end
      local octet=address:sub(start,(pos or #address+1)-1)
      if not octet:match("^%x%x$") and not (short and octet:match("^%x$")) then return N end
      value=value*256+tonumber(octet,16)
      if pos then start=pos+#sep end
    end
    return value
  end
  G._parse_mac=P.native(function(a,k)
    return parse(P.buffer(bind(a,k,"mac",1).mac))
  end)
  G._get_command_stdout=P.native(function(a,k)
    local o=bind(a,k,"command args",2)
    local argv={o.command}
    if P.truth(o.args) then argv[2]=o.args end
    local run=P.attr(P.import_module("subprocess",0),"run")
    local ok,result=pcall(P.call,run,{P.list(argv)},{{"capture_output",true}})
    if not ok then
      if P.is_exception(result) and P.matches(result,B.OSError) then return N end
      error(result,0)
    end
    if P.attr(result,"returncode")~=0 then return N end
    return method(P.import_module("io",0),"BytesIO",P.attr(result,"stdout"))
  end)
  local function search(o,position)
    local stream=call(attr("_get_command_stdout"),o.command,o.args)
    if stream==N then return N end
    local fallback=N
    for line in P.iter(stream) do
      local words={}
      for word in P.buffer(line):gmatch("%S+") do words[#words+1]=word end
      local index=position(words)
      if index and words[index] then
        local value=parse(words[index])
        if value~=N and value~=0 then
          if value & (1<<41)==0 then return value end
          if fallback==N then fallback=value end
        end
      end
    end
    return fallback
  end
  G._find_mac_under_heading=P.native(function(a,k)
    local o=bind(a,k,"command args heading",3)
    local heading=P.buffer(o.heading)
    local index
    return search(o,function(words)
      if index then return index end
      for i,word in ipairs(words) do
        if word==heading then index=i break end
      end
    end)
  end)
  G._find_mac_near_keyword=P.native(function(a,k)
    local o=bind(a,k,"command args keywords get_word_index",4)
    local keys={}
    for word in P.iter(o.keywords) do keys[P.buffer(word):lower()]=true end
    return search(o,function(words)
      for i,word in ipairs(words) do
        if keys[word:lower()] then
          local j=P.index(call(o.get_word_index,i-1))
          if j<0 then j=#words+j end
          return j+1
        end
      end
    end)
  end)
  G.getnode=P.native(function(a,k)
    bind(a,k,"",0)
    local node=attr("_node")
    if node~=N then return node end
    for getter in P.iter(attr("_GETTERS")) do
      local ok,value=pcall(call,getter)
      if ok and math.type(value)=="integer" and value>=0 and value<1<<48 then
        node=value
        break
      elseif not ok and not (P.is_exception(value) and P.matches(value,B.Exception)) then error(value,0) end
    end
    if node==N then node=call(attr("_random_getnode")) end
    P.setattr(module,"_node",node)
    return node
  end)
end
