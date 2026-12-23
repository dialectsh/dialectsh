-- SPDX-License-Identifier: MIT
-- Short option clusters, long aliases and operands in command line order.
local M = {}
function M.options(a, flags, values, names)
  local o, files, opts = {L={}}, {}, {}
  local i = 2
  while i <= #a do
    local word = a[i]
    if word == "--" then
      table.move(a,i+1,#a,#files+1,files)
      break
    elseif word:match("^%-.") then
      local first = i
      local s = word:sub(2)
      while s ~= "" do
        local k, v
        if s:sub(1,1) == "-" then
          local name, arg = s:match("^%-([^=]+)(.*)$")
          k = names[name]
          if not k then error("unrecognized option '"..word.."'",0) end
          if arg ~= "" then
            if k == "u" or k == "c" then k = k:upper() end
            if not values:find(k,1,true) then error("unexpected argument for "..word,0) end
            v = arg:sub(2)
          end
          s = ""
        else
          k,s = s:sub(1,1),s:sub(2)
        end
        if values:find(k,1,true) then
          if not v then
            if s ~= "" then v,s = s,""
            else i = i+1 v = a[i] end
          end
          if not v then error("missing argument for -"..k,0) end
          if k == "x" and not o.x then o.x = {} end
          if type(o[k]) == "table" then table.insert(o[k],v)
          else o[k] = v end
        elseif flags:find(k,1,true) then o[k] = true
        else error("invalid option -- '"..k.."'",0) end
      end
      table.move(a,first,i,#opts+1,opts)
    else files[#files+1] = word end
    i = i+1
  end
  return o, files, opts
end

function M.number(s)
  local n = tonumber(s)
  if not n or n < 0 or not math.tointeger(n) then error("invalid number: "..s,0) end
  return math.tointeger(n)
end

-- the output of a running M.gathered, not written yet, and its length
local pending,size
local function write(s)
  local ok,err = vp.write(1,s)
  if not ok then error("standard output: "..err,0) end
end
function M.flush()
  if not pending or size == 0 then return end
  local s = table.concat(pending)
  pending,size = {},0
  write(s)
end
function M.out(s)
  if not pending then return write(s) end
  pending[#pending+1],size = s,size+#s
  if size >= 65536 then M.flush() end
end
-- a message on standard error, after the output that came before it
function M.tell(s)
  M.flush()
  vp.write(2,s)
end
-- f(...) with its output written in large pieces, as GNU's stdio does where it is no terminal: a line at a time costs
-- a system call each, and `diff a b | head -2` would now and then write to a pipe that head has closed already.
-- An error, or an exit, comes after the output before it; a signal ends the command without the rest
function M.gathered(f,...)
  if pending or vp.isatty(1) then return f(...) end
  pending,size = {},0
  local result = table.pack(pcall(f,...))
  local e = result[2]
  local ended = result[1] or type(e) ~= "table" or e.k == "exit"
  local ok,werr = true,nil
  if ended then ok,werr = pcall(M.flush) end
  pending = nil
  if not result[1] then error(e,0) end
  if not ok then error(werr,0) end
  return table.unpack(result,2,result.n)
end

function M.read(path,open)
  local fd,e = 0
  if path ~= "-" then fd,e = open(path,"r") end
  if not fd then error(path..": "..e,0) end
  local chunks = {}
  repeat
    local s
    s,e = vp.read(fd,65536)
    if not s or s == "" then break end
    chunks[#chunks+1] = s
  until false
  if path ~= "-" then vp.close(fd) end
  if e then error(path..": "..e,0) end
  return table.concat(chunks)
end

function M.lines(s)
  local t = {}
  for line in s:gmatch("[^\n]*\n?") do
    if line ~= "" then t[#t+1] = line end
  end
  return t
end
return M
