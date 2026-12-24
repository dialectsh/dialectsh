-- SPDX-License-Identifier: MIT
-- Python imports subprocess for running commands and representing process results.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N,nativeMethod = P.none,P.native_method
  G.PIPE,G.STDOUT,G.DEVNULL = -1,-2,-3
  G.SubprocessError = P.class("SubprocessError",{P.builtins.Exception},{})
  local function exception(name,fields,show)
    local ns = {}
    G[name] = P.class(name,{G.SubprocessError},ns)
    ns.__init__ = nativeMethod(function(a,k)
      local t,o = a[1].attrs,H.options(k)
      for i,key in ipairs(fields) do t[key] = a[i+1] or o[key] or N end
      t.stdout = t.output
      return N
    end)
    ns.__str__ = nativeMethod(function(a) return show(a[1].attrs) end)
  end
  exception("TimeoutExpired",{"cmd","timeout","output","stderr"},function(t)
    return "Command '"..P.show(t.cmd).."' timed out after "..P.show(t.timeout).." seconds"
  end)
  exception("CalledProcessError",{"returncode","cmd","output","stderr"},function(t)
    local prefix = "Command '"..P.show(t.cmd).."' "
    if t.returncode < 0 then
      local sig = -t.returncode
      local names = {"HUP","INT","QUIT","ILL","TRAP","ABRT","BUS","FPE","KILL","USR1","SEGV","USR2","PIPE","ALRM","TERM"}
      if names[sig] then return prefix.."died with <Signals.SIG"..names[sig]..": "..sig..">." end
      return prefix.."died with unknown signal "..sig.."."
    end
    return prefix.."returned non-zero exit status "..t.returncode.."."
  end)
  local function check(rc,args,out,err)
    if rc ~= 0 then P.raise(P.call(G.CalledProcessError,{rc,args},{{"output",out or N},{"stderr",err or N}})) end
    return N
  end
  local cp = {}
  G.CompletedProcess = H.class("CompletedProcess",cp)
  cp.__init__ = nativeMethod(function(a,k)
    local t,o = a[1].attrs,H.options(k)
    for i,key in ipairs({"args","returncode","stdout","stderr"}) do t[key] = a[i+1] or o[key] or N end
    return N
  end)
  cp.check_returncode = nativeMethod(function(a)
    local t = a[1].attrs
    return check(t.returncode,t.args,t.stdout,t.stderr)
  end)
  cp.__repr__ = nativeMethod(function(a)
    local t = a[1].attrs
    local s = "CompletedProcess(args="..P.repr(t.args)..", returncode="..P.repr(t.returncode)
    for _,key in ipairs({"stdout","stderr"}) do
      if t[key] ~= N then s = s..", "..key.."="..P.repr(t[key]) end
    end
    return s..")"
  end)
  local execute = R.need("python/process_wait")(P,G,H)
  for _,name in ipairs({"run","call","check_call","check_output"}) do
    G[name] = P.native(function(a,k)
      local o = H.options(k)
      if #a > 1 or (#a == 1 and o.args ~= nil) then
        P.fail("TypeError",
          #a>1 and "Popen.__init__() takes 2 positional arguments but "..#a+1 .." were given" or "Popen.__init__() got multiple values for argument 'args'")
      end
      o.args = a[1] or o.args
      if name == "check_output" then
        for _,key in ipairs({"stdout","check"}) do
          if o[key] ~= nil then P.fail("ValueError",key.." argument not allowed, it will be overridden.") end
        end
        o.stdout = G.PIPE
        if o.input == N then o.input = (o.text or o.encoding or o.universal_newlines or o.errors) and "" or P.bytes("") end
      end
      if o.input and o.input ~= N then
        if o.stdin and o.stdin ~= N then P.fail("ValueError","stdin and input arguments may not both be used.") end
        o.stdin = G.PIPE
      end
      if P.truth(o.capture_output or false) then
        if (o.stdout and o.stdout ~= N) or (o.stderr and o.stderr ~= N) then
          P.fail("ValueError","stdout and stderr arguments may not be used with capture_output.")
        end
        o.stdout,o.stderr = G.PIPE,G.PIPE
      end
      local rc,out,err = execute(o,name == "call" or name == "check_call")
      if name == "check_call" or name == "check_output" or P.truth(o.check or false) then check(rc,o.args,out,err) end
      if name == "run" then return H.call(G.CompletedProcess,o.args,rc,out,err) end
      if name == "check_output" then return out end
      return rc
    end)
  end
  for _,name in ipairs({"getoutput","getstatusoutput"}) do
    G[name] = P.native(function(a,k)
      local o = H.options(k)
      o.args,o.shell,o.text,o.stdout,o.stderr = a[1] or o.cmd,true,true,G.PIPE,G.STDOUT
      o.cmd = nil
      local rc,s = execute(o)
      s = s:gsub("\n$","")
      if name == "getoutput" then return s end
      return P.tuple({rc,s})
    end)
  end
  G.list2cmdline = P.native(function(a,k)
    local words = {}
    local os = R.need("python/oshost").new(P,G)
    for arg in P.iter(a[1] or H.options(k).seq) do
      local s = os.path(arg)
      local quote = s == "" or s:find("[ \t]")
      s = s:gsub('(\\*)"',function(slashes) return slashes:rep(2)..'\\"' end)
      if quote then s = '"'..s:gsub("(\\+)$","%1%1")..'"' end
      words[#words+1] = s
    end
    return table.concat(words," ")
  end)
end
return M
