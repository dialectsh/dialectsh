-- SPDX-License-Identifier: MIT
-- Adapt subprocess calls for os.system and os.popen.
local function install(P,G,H)
  local U = R.need("python/stdlib")(P)
  local N,m = P.none,P.native_method
  local function subprocess(key)
    return P.attr(P.import_name("subprocess",nil,0),key)
  end
  H.define("system",1,1,function(a)
    local rc
    P.protect(function() rc = P.call(subprocess("call"),{a[1]},{{"shell",true}}) end,
      {{function() return P.builtins.PermissionError end,function(err)
        -- the shell itself was refused: a status, as from the C library's system
        vp.write(2,"sh: "..tostring(err.attrs.strerror).."\n")
        rc = 126
      end}})
    return rc < 0 and -rc or rc*256
  end,{command=1})
  local ns = {}
  local wrapper = U.class("_wrap_close",ns)
  ns.__getattr__ = m(function(a) return P.attr(a[1].file,a[2]) end)
  ns.__iter__ = m(function(a) return P.iter_object(a[1].file) end)
  ns.__enter__ = m(function(a) return a[1] end)
  local function close(p)
    U.method(p.file,"close")
    local rc = U.method(p.child,"wait")
    return rc == 0 and N or rc*256
  end
  ns.close = m(function(a) return close(a[1]) end)
  ns.__exit__ = m(function(a)
    close(a[1])
    return N
  end)
  H.define("popen",1,3,function(a)
    local mode = U.optional(a[2],"r")
    if type(a[1]) ~= "string" then
      P.fail("TypeError", "invalid cmd type ("..P.repr(P.typeof(a[1]))..", expected string)")
    end
    if mode ~= "r" and mode ~= "w" then P.fail("ValueError","invalid mode "..P.repr(mode)) end
    if a[3] == 0 or a[3] == false then P.fail("ValueError","popen() does not support unbuffered streams") end
    local p = P.instance(wrapper)
    local key = mode == "r" and "stdout" or "stdin"
    p.child = P.call(subprocess("Popen"),{a[1]},{{"shell",true},{"text",true},{key,subprocess("PIPE")},{"bufsize",a[3]}})
    p.file = P.attr(p.child,key)
    return p
  end,{cmd=1,mode=2,buffering=3})
end
return {install=install}
