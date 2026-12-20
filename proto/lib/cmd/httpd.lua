-- SPDX-License-Identifier: MIT
-- httpd DIR handles one static file request on stdin/stdout.
local R=...
local dfs=require "dfs"

local function accepts(a)
  return #a==2 and not a[2]:match("^%-") and R.eventmode("open")=="allow" and R.eventmode("look")=="allow"
end

local function request()
  local data=""
  while #data<16384 do
    local chunk=vp.read(0,4096)
    if not chunk or chunk=="" then break end
    data=data..chunk
    if data:find("\r?\n\r?\n") then
      return data:match("^(%u+) (/%S*) HTTP/1%.[01]\r?\n")
    end
  end
end

local function lookup(root,url)
  local path=url:match("^[^?]*"):gsub("%%(%x%x)",function(h) return string.char(tonumber(h,16)) end)
  if path:find("%c") then return end
  if path:sub(-1)=="/" then path=path.."index.html" end
  local base <close> = dfs.hold(root,true)
  if not base then return end
  local dir=base:dir()
  if not dir then return end
  local name=path:match("[^/]+$")
  for part in path:gmatch("([^/]+)/") do
    local sub=part~=".." and dir:sub(part)
    dir:close()
    if not sub then return end
    dir=sub
  end
  local parent <close> = dir
  local st=parent:statat(name)
  if not st or st.type~="f" then return end
  local entry <close> = parent:sibling(name)
  if not entry then return end
  local fd=entry:open("rnN")
  if not fd then return end
  local actual=dfs.fstat2(fd)
  if not actual or actual.type~="f" then
    dfs.closefd(fd)
    return
  end
  return fd,actual.size,name
end

local function reply(status,size,mime)
  local header="HTTP/1.0 "..status.."\r\nConnection: close\r\nContent-Length: "..size.."\r\n"
  if mime then header=header.."Content-Type: "..mime.."\r\n" end
  return vp.write(1,header.."\r\n")
end

local function run(S,a)
  local method,url=request()
  if not method then return reply("400 Bad Request",0) and 0 or 1 end
  if method~="GET" and method~="HEAD" then return reply("501 Not Implemented",0) and 0 or 1 end
  local fd,left,name=lookup(a[2],url)
  if not fd then return reply("404 Not Found",0) and 0 or 1 end
  local ext=name:match("%.([^.]+)$")
  local mime=ext and R.need("vmime")[ext:lower()] or "application/octet-stream"
  local ok=reply("200 OK",left,mime)
  while ok and method=="GET" and left>0 do
    local data=dfs.read(fd,math.min(32768,left))
    if not data or data=="" then ok=false break end
    ok=vp.write(1,data)
    left=left-#data
  end
  dfs.closefd(fd)
  return ok and 0 or 1
end
return {accepts=accepts,run=run}
