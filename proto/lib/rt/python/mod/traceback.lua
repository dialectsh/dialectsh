-- SPDX-License-Identifier: MIT
-- Python imports traceback for extracting frames and formatting tracebacks.
local M = {}
function M.init(P, G)
  local H = R.need("python/stdlib")(P)
  local N = P.none
  local sys = P.import_module("sys",0)
  G.FrameSummary = H.class("FrameSummary",{})
  local function extract(tb,limit)
    if limit == nil or limit == N then
      limit = H.get(sys,"tracebacklimit")
      if limit ~= N then limit = math.max(0,P.index(limit)) end
    end
    local result = {}
    while tb and tb ~= N do
      local code = tb.frame.code
      local frame = P.instance(G.FrameSummary)
      local attrs = frame.attrs
      attrs.filename,attrs.lineno,attrs.name = code.filename,tb.line,code.name
      attrs.line = code.filename:sub(1,1) ~= "<" and P.source_line(code,tb.line) or ""
      result[#result+1] = frame
      tb = tb.next
    end
    if not limit or limit == N then return result end
    if limit < 0 then return table.move(result,math.max(1,#result+1+limit),#result,1,{}) end
    return table.move(result,1,math.min(limit,#result),1,{})
  end
  G.extract_tb = P.native(function(a,k) return P.list(extract(a[1],a[2] or H.options(k).limit)) end)
  local function format(e,tb,limit,chain,out,seen)
    if not e or e == N then
      out[#out+1] = "NoneType: None\n"
      return
    end
    seen[e] = true
    local cause = e.cause and e.cause ~= N
    local prior = cause and e.cause or not e.suppressed and e.context
    if chain and prior and prior ~= N and not seen[prior] then
      format(prior,prior.trace,limit,true,out,seen)
      local message = cause and "The above exception was the direct cause of the following exception:"
        or "During handling of the above exception, another exception occurred:"
      out[#out+1] = "\n"..message.."\n\n"
    end
    local frames = extract(tb,limit)
    if #frames > 0 then out[#out+1] = "Traceback (most recent call last):\n" end
    for _,frame in ipairs(frames) do
      local f = frame.attrs
      local loc = ('  File "%s", line %d, in %s\n'):format(f.filename,f.lineno,f.name)
      if f.line ~= "" then loc = loc.."    "..f.line.."\n" end
      out[#out+1] = loc
    end
    local text = P.show(e)
    local name=P.attr(e.cls,"__qualname__")
    local module=P.attr(e.cls,"__module__")
    if module~="builtins" and module~="__main__" then
      name=(type(module)=="string" and module or "<unknown>").."."..name
    end
    out[#out+1] = name..(text ~= "" and ": "..text or "").."\n"
    local notes = H.get(e,"__notes__")
    if notes ~= N then
      for note in P.iter(notes) do out[#out+1] = P.show(note).."\n" end
    end
  end
  for _,name in ipairs({"format_exc","print_exc","format_exception","print_exception"}) do
    G[name] = P.native(function(a,k)
      local opts,out = H.options(k),{}
      local printing = name:sub(1,5) == "print"
      local current = name:sub(-4) == "_exc"
      local e,tb,index
      if current then
        e,index = P.active(),1
      else
        e,index = a[2] or opts.value or a[1],4
        tb = a[3] or opts.tb
      end
      local limit,file = a[index] or opts.limit,opts.file
      if printing then
        file = a[index+1] or file
        index = index+1
      end
      format(e,tb or (e and e.trace),limit,H.enabled(H.optional(a[index+1],opts.chain)),out,{})
      if printing then
        if not file or file == N then file = P.attr(sys,"stderr") end
        H.method(file,"write",table.concat(out))
        return N
      end
      if current then return table.concat(out) end
      return P.list(out)
    end)
  end
end
return M
