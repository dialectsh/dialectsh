-- SPDX-License-Identifier: MIT
-- Python imports email.mime.text for text MIME message construction.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local base=P.attr(P.import_module("email.message",0),"Message")
  local ns={__module__="email.mime.text"}
  G.MIMEText=P.class("MIMEText",{base},ns,{})
  ns.__init__=P.native_method(function(a,k)
    local x,o=a[1],H.options(k)
    local text=a[2] or o._text
    if type(text)~="string" then
      P.fail("TypeError", "'"..P.type_name(text).."' object has no attribute 'encode'")
    end
    local charset=a[4] or o._charset or P.none
    if charset==P.none then charset=text:find("[\128-\255]") and "utf-8" or "us-ascii" end
    H.method(base,"__init__",x,o.policy)
    P.set(x,"Content-Type",'text/'..(a[3] or o._subtype or "plain")..'; charset="'..charset..'"')
    P.set(x,"MIME-Version","1.0")
    P.set(x,"Content-Transfer-Encoding",charset=="us-ascii" and "7bit" or "base64")
    P.setattr(x,"_payload",charset=="us-ascii" and text or H.method(P.import_module("base64",0),"encodebytes",P.bytes(P.codec.encode(text,charset))).raw)
    return P.none
  end)
end
return M
