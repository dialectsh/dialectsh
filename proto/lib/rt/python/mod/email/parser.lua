-- SPDX-License-Identifier: MIT
-- Python imports email.parser for parsing message headers and nested bodies.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local nativeMethod,N=P.native_method,P.none
  local policy=P.import_module("email.policy",0)
  local messages=P.import_module("email.message",0)
  local function parse(x,s,head,nested)
    local obj=P.call(x.factory,{},{{"policy",x.policy}})
    local function defect(name,line)
      local err=H.method(P.import_module("email.errors",0),name.."Defect",line)
      H.method(x.policy,"handle_defect",obj,err)
    end
    local pos=1
    local fields=P.attr(obj,"_headers")
    -- The lines of the last header, joined when all are there. Its first ones may be empty.
    local folded
    local function unfold()
      if not folded then return end
      local text=table.concat(folded,"\n"):match("^[ \t\n]*(.*)")
      fields.data[fields.n]=P.tuple({fields.data[fields.n].data[1],text})
      folded=nil
    end
    while pos<=#s do
      local line,nextpos=s:match("^([^\r\n]*)\r?\n?()",pos)
      if nextpos==pos then break end
      if line=="" then
        pos=nextpos
        break
      end
      local key,val=line:match("^([^:%s]+):%s*(.*)")
      if key then
        unfold()
        H.method(fields,"append",P.tuple({key,val}))
      elseif line:match("^%s") and fields.n>0 then
        folded=folded or {fields.data[fields.n].data[2]}
        folded[#folded+1]=line
      elseif line:match("^%s") then defect("FirstHeaderLineIsContinuation",s:sub(pos,nextpos-1))
      elseif line:match("^:") then defect("InvalidHeader",line)
      elseif line:match("^From ") then
        if pos==1 then H.method(obj,"set_unixfrom",line)
        else defect("MisplacedEnvelopeHeader",line) end
      else
        defect("MissingHeaderBodySeparator")
        break
      end
      pos=nextpos
    end
    unfold()
    P.setattr(obj,"_payload",s:sub(pos))
    if not head and H.method(obj,"get_content_type")=="message/rfc822" then
      local child=parse(x,s:sub(pos),false,true)
      P.setattr(obj,"_payload",P.list({child}))
      return obj
    end
    local b=H.method(obj,"get_boundary")
    if not head and H.method(obj,"get_content_type"):match("^multipart/") then
      if b==N then
        defect("NoBoundaryInMultipart")
        if not nested then defect("MultipartInvariantViolation") end
        return obj
      end
      local enc=H.method(obj,"get","Content-Transfer-Encoding","7bit"):lower()
      if enc~="7bit" and enc~="8bit" and enc~="binary" then defect("InvalidMultipartContentTransferEncoding") end
      local closed=false
      local parts,part={},nil
      for line in (P.attr(obj,"_payload").."\n"):gmatch("(.-)\r?\n") do
        if line=="--"..b or line=="--"..b.."--" then
          if part then parts[#parts+1]=parse(x,table.concat(part,"\n"),false,true) end
          if line=="--"..b.."--" then
            closed=true
            break
          end
          part={}
        elseif part then part[#part+1]=line end
      end
      if not part then
        defect("StartBoundaryNotFound")
        if not nested then defect("MultipartInvariantViolation") end
      elseif not closed then
        defect("CloseBoundaryNotFound")
        if part[#part]=="" then table.remove(part) end
        parts[#parts+1]=parse(x,table.concat(part,"\n"),false,true)
      end
      if #parts>0 then P.setattr(obj,"_payload",P.list(parts)) end
    end
    return obj
  end
  for _,name in ipairs({"Parser","BytesParser","HeaderParser","BytesHeaderParser"}) do
    local ns={}
    G[name]=H.class(name,ns)
    ns.__init__=nativeMethod(function(a,k)
      local x,o=a[1],H.options(k)
      x.policy=o.policy or P.attr(policy,"compat32")
      x.factory=a[2] or o._class or N
      if x.factory==N then x.factory=H.get(x.policy,"message_factory") end
      if x.factory==N then
        x.factory=P.attr(messages,P.isinstance(x.policy,P.attr(policy,"EmailPolicy")) and "EmailMessage" or "Message")
      end
      return N
    end)
    local bytes=name:match("^Bytes")
    for _,key in ipairs({"parse",bytes and "parsebytes" or "parsestr"}) do
      ns[key]=nativeMethod(function(a,k)
        local s=key=="parse" and H.method(a[2],"read") or a[2]
        if bytes then s=P.buffer(s) elseif type(s)~="string" then P.fail("TypeError", "initial_value must be str or None, not "..P.type_name(s)) end
        return parse(a[1],s,name:find("Header") or P.truth(H.optional(a[3],H.options(k).headersonly or false)))
      end)
    end
  end
end
return M
