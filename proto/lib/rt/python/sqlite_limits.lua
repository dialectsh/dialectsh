-- SPDX-License-Identifier: MIT
-- Enforce limits visible at the Python connection boundary.
return function(P,G,H,conn,method,db,programming,probe)
  local maxima={
    [G.SQLITE_LIMIT_SQL_LENGTH]=1000000000,
    [G.SQLITE_LIMIT_VARIABLE_NUMBER]=32766,
    [G.SQLITE_LIMIT_LENGTH]=1000000000,
  }
  local _,rows=probe:exec("PRAGMA compile_options",{},0)
  for _,row in ipairs(rows) do
    local name,value=row[1]:match("^MAX_(%w[%w_]*)=(%d+)$")
    local key=name and G["SQLITE_LIMIT_"..name]
    if maxima[key] then maxima[key]=tonumber(value) end
  end
  probe:close()
  local function number(value)
    local n=P.index(value)
    if n < -2147483648 or n > 2147483647 then
      P.fail("OverflowError", "Python int too large to convert to C int")
    end
    return n
  end
  local function limit(cx,key,value)
    key=number(key)
    if value~=nil then value=number(value) end
    db(cx)
    if key<0 or key>G.SQLITE_LIMIT_WORKER_THREADS then programming("'category' is out of bounds") end
    if not maxima[key] then P.raise(H.call(G.NotSupportedError,"limit requires native SQLite support")) end
    local before=cx.limits[key] or maxima[key]
    if value and value>=0 then cx.limits[key]=math.min(maxima[key],value) end
    return before
  end
  conn.getlimit=method("category",1,limit,"getlimit")
  conn.setlimit=method("category limit",2,limit,"setlimit")
  return function(cx,sql)
    if #sql>(cx.limits[G.SQLITE_LIMIT_SQL_LENGTH] or maxima[G.SQLITE_LIMIT_SQL_LENGTH]) then
      P.raise(H.call(G.DataError,"query string is too large"))
    end
  end
end
