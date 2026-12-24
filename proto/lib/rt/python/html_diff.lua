-- SPDX-License-Identifier: MIT
-- Render side-by-side comparisons for difflib.HtmlDiff.
return function(P,G,H,matcher,groups)
  local ns={}
  G.HtmlDiff=H.class("HtmlDiff",ns)
  -- CPython defines HtmlDiff in Python, so tests may assign its class attributes.
  G.HtmlDiff.order={}
  ns.__init__=P.native_method(function(a,k)
    local o=H.bind(a,k,{"self","tabsize","wrapcolumn","linejunk","charjunk"})
    a[1].tabs=P.index(o.tabsize or 8)
    if o.wrapcolumn and o.wrapcolumn~=P.none then
      a[1].width=P.index(o.wrapcolumn)
      if a[1].width<1 then P.fail("ValueError", "wrapcolumn must be positive") end
    end
    a[1].junk=o.linejunk
    return P.none
  end)
  local function render(o)
    local obj=o.self
    local function prepare(lines)
      local out={}
      for line in P.iter(lines) do out[#out+1]=H.method(line,"rstrip","\n") end
      return P.list(out)
    end
    local seq=matcher(prepare(o.fromlines),prepare(o.tolines),obj.junk,true)
    local codes=seq.codes()
    local blocks=P.truth(o.context or false) and groups(codes,P.index(o.numlines or 5)) or {codes}
    local out={'<table class="diff">'}
    local function header(s)
      return '<th colspan="2" class="diff_header">'..(s or "")..'</th>'
    end
    if P.truth(o.fromdesc or "") or P.truth(o.todesc or "") then
      out[#out+1]="<thead><tr>"..header(o.fromdesc)..header(o.todesc).."</tr></thead>"
    end
    local function cell(line,n,style)
      if not line then return "<td></td><td></td>" end
      line=H.method(line:match("^(.*[^\r\n])") or "","expandtabs",obj.tabs)
      local pieces={}
      local width=obj.width or math.maxinteger
      for i=0,P.length(line),width do
        if i>0 and i==P.length(line) then break end
        local text=P.get(line,P.slice(i,obj.width and i+width or P.none,P.none))
        pieces[#pieces+1]=text:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"):gsub(" ","&nbsp;")
      end
      local text=table.concat(pieces,"<br />")
      if style then text='<span class="diff_'..style..'">'..text..'</span>' end
      return '<td class="diff_header">'..n..'</td><td>'..text..'</td>'
    end
    for _,block in ipairs(blocks) do
      out[#out+1]="<tbody>"
      for _,code in ipairs(block) do
        local tag,l,h,r,s=table.unpack(code)
        for i=1,math.max(h-l,s-r) do
          local x=l+i<=h and seq.x[l+i]
          local y=r+i<=s and seq.y[r+i]
          local changed=tag=="replace" and x and y and "chg"
          local left=cell(x,l+i,changed or not y and "sub")
          local right=cell(y,r+i,changed or not x and "add")
          out[#out+1]="<tr>"..left..right.."</tr>"
        end
      end
      out[#out+1]="</tbody>"
    end
    return table.concat(out,"\n").."\n</table>"
  end
  for _,name in ipairs({"make_file","make_table"}) do
    ns[name]=P.native_method(function(a,k)
      local args={"self","fromlines","tolines","fromdesc","todesc","context","numlines"}
      local o=H.bind(a,k,args,name=="make_file" and {charset=true} or nil)
      local body=render(o)
      if name=="make_table" then return body end
      local charset=o.charset or "utf-8"
      if not charset:match("^[%w._-]+$") then
        P.fail("ValueError", "invalid character set: "..P.repr(charset))
      end
      local css=".diff{font-family:monospace}.diff_add{background:#afa}.diff_sub{background:#faa}.diff_chg{background:#ffa}"
      local page='<!DOCTYPE html><html><head><meta http-equiv="Content-Type" content="text/html; charset='..charset..'"><style>'..css..'</style></head><body>'..body..'</body></html>'
      return H.method(H.method(page,"encode",charset,"xmlcharrefreplace"),"decode",charset)
    end)
  end
end
