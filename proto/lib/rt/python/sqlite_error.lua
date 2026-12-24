-- SPDX-License-Identifier: MIT
-- The host exposes messages, so only assign codes for known diagnostics.
return function(P,G,H)
  local codes={
    ["unable to open database file"]="CANTOPEN",
    ["not authorized"]="AUTH",
    ["database is locked"]="BUSY",
    ["database table is locked"]="LOCKED",
    ["attempt to write a readonly database"]="READONLY",
    ["file is not a database"]="NOTADB",
    ["string or blob too big"]="TOOBIG",
    ["datatype mismatch"]="MISMATCH",
    ["FOREIGN KEY constraint failed"]="CONSTRAINT_FOREIGNKEY",
    ["CHECK constraint failed"]="CONSTRAINT_CHECK",
    ["NOT NULL constraint failed"]="CONSTRAINT_NOTNULL",
    ["UNIQUE constraint failed"]="CONSTRAINT_UNIQUE",
  }
  return function(cls,message)
    -- a remark of the host's follows SQLite's own words in parentheses
    local code=codes[message] or codes[message:match("^(.- constraint failed):") or message:match("^(.-) %(")]
    if message:match("^no such ") or message:match("syntax error$") then code="ERROR" end
    local exc=H.call(cls,message)
    if code then
      local name="SQLITE_"..code
      exc.attrs.sqlite_errorcode=G[name]
      exc.attrs.sqlite_errorname=name
    end
    P.raise(exc)
  end
end
