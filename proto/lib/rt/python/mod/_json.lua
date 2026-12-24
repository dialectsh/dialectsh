-- SPDX-License-Identifier: MIT
-- Low-level JSON callbacks shared with the json package.
local M={}
function M.init(P,G)
  local H=R.need("python/stdlib")(P)
  local N=P.none
  local function expose(name,fn)
    local f=P.native(fn)
    f.function_name,f.function_module=name,"_json"
    G[name]=f
  end
  for _,name in ipairs({"encode_basestring","encode_basestring_ascii"}) do
    expose(name,function(a,k)
      if #a~=1 or #k>0 or type(P.payload(a[1]))~="string" then
        if #a~=1 or #k>0 then P.bad_call(a,k,1,1) end
        P.fail("TypeError","first argument must be a string, not "..P.type_name(a[1]))
      end
      if not P.json_write then P.import_module("json",0) end
      return P.json_write(a[1],{ensure_ascii=name=="encode_basestring_ascii"})
    end)
  end
  expose("scanstring",function(a,k)
    if #k>0 or #a<2 or #a>3 or type(P.payload(a[1]))~="string" then
      if #k>0 or #a<2 or #a>3 then P.bad_call(a,k,2,3) end
      P.fail("TypeError","first argument must be a string, not "..P.type_name(a[1]))
    end
    local json=P.import_module("json",0)
    local opts={strict=H.enabled(a[3]),error_class=P.attr(json,"JSONDecodeError")}
    return P.json_read(a[1],opts,P.index(a[2]),true)
  end)
  expose("make_scanner",function(a,k)
    local o=H.bind(a,k,{"context"})
    if o.context==nil then P.missing_arguments(o, {"context"}, 1) end
    return P.attr(o.context,"raw_decode")
  end)
  expose("make_encoder",function(a,k)
    local bind=R.need("python/testargs")(P)
    local o=bind(a,k,"markers default encoder indent key_separator item_separator sort_keys skipkeys allow_nan",9)
    if o.markers~=N and P.kind(P.payload(o.markers))~="dict" then
      P.fail("TypeError","make_encoder() argument 1 must be dict or None, not "..P.typeof(o.markers).name)
    end
    if type(o.key_separator)~="string" or type(o.item_separator)~="string" then
      P.fail("TypeError",
        type(o.key_separator)~="string" and P.must_be("make_encoder() argument 5","str",o.key_separator) or P.must_be("make_encoder() argument 6","str",o.item_separator))
    end
    o.separators=P.tuple({o.item_separator,o.key_separator})
    o.sort_keys=P.truth(o.sort_keys)
    o.skipkeys=P.truth(o.skipkeys)
    o.allow_nan=P.truth(o.allow_nan)
    o.check_circular=o.markers~=N
    if not P.json_write then P.import_module("json",0) end
    local write=P.json_write
    return P.native(function(args,kw)
      local v=bind(args,kw,"obj _current_indent_level",2)
      local level=P.index(v._current_indent_level)
      if o.indent~=N and type(o.indent)~="string" then
        P.fail("TypeError", P.must_be("indent","a string or None",o.indent))
      end
      return P.tuple({write(v.obj,o,level)})
    end)
  end)
end
return M
