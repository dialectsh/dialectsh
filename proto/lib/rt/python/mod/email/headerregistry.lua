-- SPDX-License-Identifier: MIT
-- Python imports email.headerregistry for typed headers, address groups and header lookup.
local M = {}
function M.init(P, G)
  local H=R.need("python/stdlib")(P)
  local nativeMethod,N=P.native_method,P.none
  local function check(text)
    if type(text)~="string" then P.fail("TypeError", P.must_be("argument","str",text)) end
    if text:find("[\r\n]") then P.fail("ValueError","invalid line break in address") end
    return text
  end
  local address={}
  G.Address=H.class("Address",address)
  address.__init__=nativeMethod(function(a,k)
    local o=H.bind(a,k,{"self","display_name","username","domain","addr_spec"})
    local name=check(H.optional(o.display_name,""))
    local user,domain=check(H.optional(o.username,"")),check(H.optional(o.domain,""))
    if o.addr_spec and o.addr_spec~=N then
      if user~="" or domain~="" then
        P.fail("TypeError", "addrspec specified when username and/or domain also specified")
      end
      user,domain=check(o.addr_spec):match("^(.+)@([^@%s]+)$")
      if not user then P.fail("ValueError","invalid addr_spec") end
      user=user:gsub('^"(.*)"$','%1')
    end
    local v=a[1].attrs
    v.display_name,v.username,v.domain=name,user,domain
    if user:find('[%s@,;:<>%(%)%[%]"\\]') then user='"'..user:gsub('(["\\])','\\%1')..'"' end
    v.addr_spec=user..(domain~="" and "@"..domain or "")
    if v.addr_spec=="" then v.addr_spec="<>" end
    return N
  end)
  address.__str__=nativeMethod(function(a)
    local v=a[1].attrs
    return H.method(P.import_module("email.utils",0),"formataddr",P.tuple({v.display_name,v.addr_spec}))
  end)
  local group={}
  G.Group=H.class("Group",group)
  group.__init__=nativeMethod(function(a,k)
    local o=H.bind(a,k,{"self","display_name","addresses"})
    local v=a[1].attrs
    v.display_name=o.display_name or N
    if v.display_name~=N then check(v.display_name) end
    v.addresses=P.tuple(o.addresses and o.addresses~=N and H.array(o.addresses) or {})
    return N
  end)
  group.__str__=nativeMethod(function(a)
    local v,items=a[1].attrs,{}
    for item in P.iter(v.addresses) do items[#items+1]=P.show(item) end
    local text=table.concat(items,", ")
    if v.display_name==N then return text end
    return v.display_name..":"..(#items>0 and " " or "")..text..";"
  end)
  G.BaseHeader=P.class("BaseHeader",{P.builtins.str},{})
  G.UnstructuredHeader=P.class("UnstructuredHeader",{},{max_count=N},{})
  G.UniqueUnstructuredHeader=P.class("UniqueUnstructuredHeader",{G.UnstructuredHeader},{max_count=1},{})
  local header={__module__="email.headerregistry"}
  G._UnstructuredHeader=P.class("_UnstructuredHeader",{G.UnstructuredHeader,G.BaseHeader},header,{})
  header.__reduce__=nativeMethod(function(a)
    local obj=a[1]
    return P.tuple({obj.cls,P.tuple({P.payload(obj)}),P.attr(obj,"__dict__")})
  end)
  local registry={}
  G.HeaderRegistry=H.class("HeaderRegistry",registry)
  G._UniqueUnstructuredHeader=P.class("_UniqueUnstructuredHeader",{G.UniqueUnstructuredHeader,G.BaseHeader},header,{})
  registry.__init__=nativeMethod(function(a,k)
    local o=H.bind(a,k,{"self","base_class","default_class","use_default_map"})
    local obj=a[1]
    obj.attrs.registry=P.dict()
    obj.attrs.base_class=o.base_class or G.BaseHeader
    obj.attrs.default_class=o.default_class or G.UnstructuredHeader
    if H.enabled(o.use_default_map) then
      local unique={"subject","date","orig-date","sender","from","to","cc","bcc","reply-to","message-id",
        "mime-version","content-type","content-disposition","content-transfer-encoding"}
      for _,key in ipairs(unique) do P.set(obj.attrs.registry,key,G.UniqueUnstructuredHeader) end
    end
    return N
  end)
  registry.map_to_type=nativeMethod(function(a)
    P.set(a[1].attrs.registry,H.method(a[2],"lower"),a[3])
    return N
  end)
  registry.__getitem__=nativeMethod(function(a)
    local v=a[1].attrs
    local cls=P.lookup(v.registry,H.method(a[2],"lower")) or v.default_class
    if cls==G.UniqueUnstructuredHeader and v.base_class==G.BaseHeader then return G._UniqueUnstructuredHeader end
    if cls==G.UnstructuredHeader and v.base_class==G.BaseHeader then return G._UnstructuredHeader end
    return P.class("_"..cls.name,{cls,v.base_class},{},{})
  end)
  registry.__call__=nativeMethod(function(a)
    local cls=P.get(a[1],a[2])
    local header=H.call(cls,check(a[3]))
    P.setattr(header,"name",a[2])
    P.setattr(header,"defects",P.tuple({}))
    return header
  end)
end
return M
