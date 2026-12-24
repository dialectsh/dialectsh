-- SPDX-License-Identifier: MIT
-- Python imports email.errors for message defects and charset errors.
local M = {}
function M.init(P, G)
  G.MessageError=P.class("MessageError",{P.builtins.Exception},{})
  G.MessageParseError=P.class("MessageParseError",{G.MessageError},{})
  G.HeaderParseError=P.class("HeaderParseError",{G.MessageParseError},{})
  G.CharsetError=P.class("CharsetError",{G.MessageError},{})
  G.MessageDefect=P.class("MessageDefect",{P.builtins.ValueError},{})
  G.MessageDefect.namespace.__init__=P.native_method(function(a)
    a[1].attrs.line=a[2] or P.none
    return P.none
  end)
  for _,key in ipairs({"NoBoundaryInMultipartDefect","CloseBoundaryNotFoundDefect",
    "MissingHeaderBodySeparatorDefect","MisplacedEnvelopeHeaderDefect","InvalidHeaderDefect",
    "FirstHeaderLineIsContinuationDefect","InvalidMultipartContentTransferEncodingDefect",
    "UndecodableBytesDefect","MultipartInvariantViolationDefect","StartBoundaryNotFoundDefect",
    "InvalidBase64PaddingDefect","InvalidBase64CharactersDefect","InvalidBase64LengthDefect"}) do
    G[key]=P.class(key,{G.MessageDefect},{})
  end
end
return M
