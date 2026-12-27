-- SPDX-License-Identifier: MIT
local R=...
local M={}
function M.fail(msg,status)
  vp.write(2,msg.."\n")
  error({k="exit",n=status or 1},0)
end

-- the whole of a file | nil, error, true: it opened, but reading failed
function M.read(path)
  local fd,e
  if not path or path=="-" then fd=0 else fd,e=vp.open(path,"r") end
  if not fd then return nil,e end
  local chunks={}
  while true do
    local s,err=vp.read(fd,65536)
    if not s or s=="" then
      if fd~=0 then vp.close(fd) end
      if not s then return nil,err,true end
      return table.concat(chunks)
    end
    chunks[#chunks+1]=s
  end
end

function M.input(path)
  local s,e=M.read(path)
  if not s then M.fail((path or "-")..": "..tostring(e)) end
  return s
end

function M.write(path,s)
  local fd,e=vp.open(path,"w")
  if not fd then return nil,e end
  local ok,err=vp.write(fd,s)
  -- some file systems tell a failed write only when the file is closed
  local closed,why=vp.close(fd)
  if ok and not closed then return nil,why end
  return ok,err
end

function M.locale(S)
  for _,k in ipairs{"LC_ALL","LC_CTYPE","LANG"} do
    local v=R.get(S,k)
    if v and v~="" then return v end
  end
  return "C"
end
return M
