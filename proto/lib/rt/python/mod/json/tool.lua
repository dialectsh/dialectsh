-- SPDX-License-Identifier: MIT
-- The json.tool command validates and formats JSON documents.
local M={}
function M.entry(P)
  local H=R.need("python/stdlib")(P)
  local transfer,run=R.need("python/command_io")(P,H)
  local json=P.import_module("json",0)
  local argparse=P.import_module("argparse",0)
  local parser=H.call(P.attr(argparse,"ArgumentParser"),"python -m json.tool")
  local function add(owner,name,key,value)
    P.call(P.attr(owner,"add_argument"),{name},{{key,value}})
  end
  add(parser,"infile","nargs","?")
  add(parser,"outfile","nargs","?")
  for _,name in ipairs({"--sort-keys","--no-ensure-ascii","--json-lines"}) do add(parser,name,"action","store_true") end
  local group=H.method(parser,"add_mutually_exclusive_group")
  add(group,"--indent","type",P.builtins.int)
  for _,name in ipairs({"--no-indent","--tab","--compact"}) do add(group,name,"action","store_true") end
  local args=H.method(parser,"parse_args")
  local indent=P.attr(args,"indent")
  if indent==P.none then indent=4 end
  if P.attr(args,"tab") then indent="\t" end
  local compact=P.attr(args,"compact")
  if compact or P.attr(args,"no_indent") then indent=P.none end
  local opts={{"sort_keys",P.attr(args,"sort_keys")},{"ensure_ascii",not P.attr(args,"no_ensure_ascii")},{"indent",indent}}
  if compact then opts[#opts+1]={"separators",P.tuple({",",":"})} end
  return run(function()
    local input=transfer(P.attr(args,"infile"),false)
    local output={}
    local function format(text)
      local value=H.method(json,"loads",text)
      output[#output+1]=P.call(P.attr(json,"dumps"),{value},opts).."\n"
    end
    if P.attr(args,"json_lines") then
      for line in P.iter(H.method(input,"splitlines",true)) do format(line) end
    else format(input) end
    transfer(P.attr(args,"outfile"),false,table.concat(output))
  end)
end
function M.init(P,G)
  G.main=P.native(function(a,k)
    if #a>0 or #k>0 then P.bad_call(a, k, 0, 0) end
    return M.entry(P)
  end)
end
return M
