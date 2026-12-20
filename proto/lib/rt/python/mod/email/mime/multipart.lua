-- SPDX-License-Identifier: MIT
-- Python imports email.mime.multipart for multipart MIME message construction.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local base=P.attr(P.import_module("email.message",0),"Message")
  local ns={__module__="email.mime.multipart"}
  G.MIMEMultipart=P.class("MIMEMultipart",{base},ns,{})
  ns.__init__=P.native_method(function(a,k)
    local x,o=a[1],H.options(k)
    H.method(base,"__init__",x,o.policy)
    local b=a[3] or o.boundary or P.none
    local t="multipart/"..(a[2] or o._subtype or "mixed")
    P.set(x,"Content-Type",t..(b==P.none and "" or '; boundary="'..b..'"'))
    P.set(x,"MIME-Version","1.0")
    local parts=a[4] or o._subparts or P.none
    P.setattr(x,"_payload",P.list(parts==P.none and {} or H.array(parts)))
    return P.none
  end)
end
return M
