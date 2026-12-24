-- SPDX-License-Identifier: MIT
-- Python imports sqlite3.__main__ for the sqlite3 command-line entry point.
local raiseConstructed = R.need("python/mod/native-helpers").raiseConstructed
local M = {command = true}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local B,call,method=P.builtins,H.call,H.method
  local db,sys=P.import_module("sqlite3",0),P.import_module("sys",0)
  local version=P.attr(db,"sqlite_version")
  local function diagnostic(message)
    method(P.attr(sys,"stderr"),"write",message.."\n")
  end
  local function execute(cx,sql)
    local ok,e=pcall(function()
      for row in P.iter(method(cx,"execute",sql)) do call(B.print,row) end
    end)
    if ok then return true end
    if not P.is_exception(e) or not P.matches(e,P.attr(db,"Error")) then error(e,0) end
    local name=P.typeof(e).name
    if name=="OperationalError" and P.show(e):find("syntax error") then name=name.." (SQLITE_ERROR)" end
    diagnostic(name..": "..P.show(e))
    return false
  end
  local function interact(cx,path)
    diagnostic("sqlite3 shell, running on SQLite version "..version)
    diagnostic("Connected to "..(path==":memory:" and "a transient in-memory database" or path))
    local sql=""
    while true do
      local ok,line=pcall(call,B.input,sql=="" and "sqlite> " or "    ... ")
      if not ok then
        if P.is_exception(line) and P.matches(line,B.EOFError) then return end
        error(line,0)
      end
      local command=line:match("^%s*%.%s*(.-)%s*$")
      if sql=="" and command then
        if command=="quit" then return
        elseif command=="version" then call(B.print,version)
        elseif command=="help" then call(B.print,".help  .version  .quit")
        elseif command~="" then diagnostic("Error: unknown command "..command) end
      elseif sql~="" or line:find("%S") then
        sql=sql..line.."\n"
        if method(db,"complete_statement",sql) then
          execute(cx,sql)
          sql=""
        end
      end
    end
  end
  G.main=P.native(function(a,k)
    if #k>0 or #a>1 then P.bad_call(a, k, 0, 1) end
    local args=H.array(H.optional(a[1],P.attr(sys,"argv")))
    if #a==0 then table.remove(args,1) end
    local status=0
    local path=args[1] or ":memory:"
    for _,v in ipairs(args) do
      if type(v)~="string" then P.fail("TypeError", P.must_be("arguments","str",v)) end
    end
    if path=="--version" or path=="-v" then call(B.print,"SQLite version "..version)
    elseif path=="--help" or path=="-h" then call(B.print,"usage: python -m sqlite3 [-h] [-v] [database] [sql]")
    elseif #args>2 or path:sub(1,1)=="-" then
      diagnostic("usage: python -m sqlite3 [-h] [-v] [database] [sql]")
      status=2
    else
      local cx=method(db,"connect",path)
      local close <close> = setmetatable({},{__close=function() method(cx,"close") end})
      if not args[2] then interact(cx,path)
      elseif not execute(cx,args[2]) then status=1 end
    end
    raiseConstructed(P,H,B.SystemExit,status)
  end)
end
return M
