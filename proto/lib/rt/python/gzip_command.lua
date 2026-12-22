-- SPDX-License-Identifier: MIT
-- Command-line compression and decompression for python -m gzip.
return function(P)
  local H=R.need("python/stdlib")(P)
  local transfer,run=R.need("python/command_io")(P,H)
  local gzip=P.import_module("gzip",0)
  local argparse=P.import_module("argparse",0)
  local parser=H.call(P.attr(argparse,"ArgumentParser"),"gzip.py")
  local options=H.method(parser,"add_mutually_exclusive_group")
  local add=P.attr(options,"add_argument")
  for _,names in ipairs({{"--fast"},{"--best"},{"-d","--decompress"}}) do
    P.call(add,names,{{"action","store_true"}})
  end
  P.call(P.attr(parser,"add_argument"),{"file"},{{"nargs","*"}})
  local args=H.method(parser,"parse_args")
  local decompress=P.attr(args,"decompress")
  local files=H.array(P.attr(args,"file"))
  if #files==0 then files[1]="-" end
  local level=P.attr(args,"fast") and 1 or 9
  return run(function()
    for _,path in ipairs(files) do
      local dest="-"
      if path~="-" then
        if decompress then
          if path:sub(-3)~=".gz" then P.fail("ValueError","Not a gzipped file: "..path) end
          dest=path:sub(1,-4)
        else dest=path..".gz" end
      end
      local input=transfer(path,true)
      local result
      if decompress then result=H.method(gzip,"decompress",input)
      else result=H.method(gzip,"compress",input,level) end
      transfer(dest,true,result)
    end
  end)
end
