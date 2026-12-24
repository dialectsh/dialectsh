-- SPDX-License-Identifier: MIT
-- Collect socket information for psutil process queries.
return function(P,H,descriptors)
  local addr = H.record("addr","ip port")
  local conn = H.record("pconn","fd family type laddr raddr status")
  local states = {"ESTABLISHED","SYN_SENT","SYN_RECV","FIN_WAIT1","FIN_WAIT2","TIME_WAIT",
    "CLOSE","CLOSE_WAIT","LAST_ACK","LISTEN","CLOSING"}
  local function endpoint(text)
    local hex,port = text:match("(%x+):(%x+)")
    if port == "0000" then return P.tuple({}) end
    local ip = string.unpack("<I4",string.pack(">I4",tonumber(hex,16)))
    return addr(("%d.%d.%d.%d"):format(ip>>24,ip>>16&255,ip>>8&255,ip&255),tonumber(port,16))
  end
  local kinds = {inet=true,inet4=true,inet6=true,all=true,unix=true,tcp=true,tcp4=true,tcp6=true,udp=true,udp4=true,udp6=true}
  return function(p,kind)
    kind = H.optional(kind,"inet")
    if not kinds[kind] then
      P.fail("ValueError",
        "invalid "..P.repr(kind).." kind argument; valid kinds are: 'all', 'inet', 'inet4', 'inet6', 'tcp', 'tcp4', 'tcp6', 'udp', 'udp4', 'udp6', 'unix'")
    end
    local sockets,t = {},{}
    for _,row in ipairs(descriptors(p)) do
      local link = H.fs.readlink(p.base.."fd/"..row[1])
      local inode = link and link:match("^socket:%[(%d+)%]")
      if inode then sockets[tonumber(inode)] = tonumber(row[1]) end
    end
    if next(sockets) then
      for i,proto in ipairs({"tcp","udp"}) do
        if kind == "all" or kind == "inet" or kind == "inet4" or kind == proto or kind == proto.."4" then
          for line in (H.read(p.base.."net/"..proto) or ""):gmatch("[^\n]+") do
            local a = H.words(line)
            local fd = sockets[a[10]]
            if fd then
              local status = i == 1 and states[tonumber(tostring(a[4]),16)] or "NONE"
              t[#t+1] = conn(fd,2,i,endpoint(a[2]),endpoint(a[3]),status)
            end
          end
        end
      end
    end
    return P.list(t)
  end
end
