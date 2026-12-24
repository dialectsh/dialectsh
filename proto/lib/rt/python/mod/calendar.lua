-- SPDX-License-Identifier: MIT
-- Python imports calendar for Gregorian calendar grids and text and HTML formatting.
local helpers = R.need("python/mod/native-helpers")
local checkPositional = helpers.checkPositional
local defineDictClass = helpers.defineDictClass
local raiseConstructed = helpers.raiseConstructed
local UNIX_EPOCH_ORDINAL = 719163
local M = {command = true}
function M.init(P, G)
  local D=R.need("python/gregorian")
  local H=R.need("python/stdlib")(P)
  local days={"Monday","Tuesday","Wednesday","Thursday","Friday","Saturday","Sunday"}
  local months={"","January","February","March","April","May","June","July","August","September","October","November","December"}
  local enum=P.attr(P.import_name("enum",nil,0),"IntEnum")
  for key,names in pairs({day=days,month=months}) do
    local short,values={},P.dict()
    for i,name in ipairs(names) do
      short[i]=name:sub(1,3)
      if name~="" then P.set(values,name:upper(),i-1) end
    end
    local title=key=="day" and "Day" or "Month"
    local cls=H.call(enum,title,values)
    cls.namespace.__module__="calendar"
    cls.namespace.__repr__=P.native_method(function(a) return "calendar."..a[1].label end)
    G[title]=cls
    for name in P.iter(values) do G[name]=P.attr(cls,name) end
    G[key.."_name"]=P.list(names)
    G[key.."_abbr"]=P.list(short)
  end
  local function def(name,args,f)
    G[name]=D.bind(P,args,function(...)
      local a={...}
      local i=0
      for key in args:gmatch("%w+") do
        i=i+1
        if key~="w" and key~="l" and a[i]==nil then
          P.fail("TypeError",name.."() missing 1 required positional argument: '"..key.."'")
        end
      end
      if name~="timegm" then
        for i,v in pairs(a) do a[i]=D.index(P,v) end
      end
      return f(table.unpack(a,1,select("#",...)))
    end)
  end
  G.IllegalMonthError=P.class("IllegalMonthError",{P.builtins.ValueError,P.builtins.IndexError},{__module__="calendar"})
  local function check(m)
    if m<1 or m>12 then
      raiseConstructed(P,H,G.IllegalMonthError,"bad month number "..m.."; must be 1-12")
    end
  end
  local function weekday(y,m,d)
    if m<1 or m>12 then P.fail("ValueError","month must be in 1..12") end
    if d<1 or d>D.length(y,m) then P.fail("ValueError","day is out of range for month") end
    return G[days[(D.ordinal(y%400,m,d)-1)%7+1]:upper()]
  end
  def("isleap","year",D.leap)
  def("leapdays","y1 y2",function(a,b) return D.leaps(b)-D.leaps(a) end)
  def("weekday","year month day",weekday)
  def("monthrange","year month",function(y,m)
    check(m)
    return P.tuple({weekday(y,m,1),D.length(y,m)})
  end)
  def("timegm","tuple",function(t)
    local a=H.array(t)
    if #a<6 then P.fail("ValueError","not enough values to unpack (expected 6, got "..#a..")") end
    local year,month,day,hour,minute,second=table.unpack(a)
    year,month=D.index(P,year),D.index(P,month)
    weekday(year,month,1)
    if year<1 or year>9999 then P.fail("ValueError","year "..year.." is out of range") end
    return (D.ordinal(year,month,day)-UNIX_EPOCH_ORDINAL)*86400+hour*3600+minute*60+second
  end)
  G.IllegalWeekdayError=P.class("IllegalWeekdayError",{P.builtins.ValueError},{__module__="calendar"})
  local first=0
  def("firstweekday","",function() return first end)
  def("setfirstweekday","firstweekday",function(n)
    if n<0 or n>6 then raiseConstructed(P,H,G.IllegalWeekdayError,"bad weekday number "..n.."; must be 0 (Monday) to 6 (Sunday)") end
    first=n
    return P.none
  end)
  local function weeks(y,m,startday)
    check(m)
    local rows,n={},D.length(y,m)
    for start=1-(P.payload(weekday(y,m,1))-(startday or first))%7,n,7 do
      local row={}
      for d=start,start+6 do row[#row+1]=d>=1 and d<=n and d or 0 end
      rows[#rows+1]=row
    end
    return rows
  end
  def("monthcalendar","year month",function(y,m)
    local rows=weeks(y,m,first)
    for i,row in ipairs(rows) do rows[i]=P.list(row) end
    return P.list(rows)
  end)
  local function center(s,w)
    local gap=math.max(w-#s,0)
    local left=gap//2+gap%2*(w%2)
    return (" "):rep(left)..s..(" "):rep(gap-left)
  end
  local function month(y,m,w,l,first,hideyear)
    local rows=weeks(y,m,first)
    w,l=math.max(w or 0,2),math.max(l or 0,1)
    if w+l>1000000 then P.fail("MemoryError") end
    local lines={center(months[m+1]..(hideyear and "" or " "..y),7*w+6)}
    local header={}
    for i=0,6 do
      local name=days[(first+i)%7+1]
      header[i+1]=center(name:sub(1,w>=9 and w or math.min(w,3)),w)
    end
    lines[2]=table.concat(header," ")
    for _,row in ipairs(rows) do
      for i,d in ipairs(row) do row[i]=center(d==0 and "" or string.format("%2d",d),w) end
      lines[#lines+1]=table.concat(row," ")
    end
    local sep=("\n"):rep(l)
    for i,s in ipairs(lines) do lines[i]=s:gsub(" +$","") end
    return table.concat(lines,sep)..sep
  end
  def("month","theyear themonth w l",function(y,m,w,l) return month(y,m,w,l,first) end)
  local base,text,html={},{},{}
  G.Calendar=H.class("Calendar",base)
  G.TextCalendar=defineDictClass(P, "TextCalendar",{G.Calendar},text)
  G.HTMLCalendar=defineDictClass(P, "HTMLCalendar",{G.Calendar},html)
  local function bindMethod(ns,key,args,fn)
    ns[key]=D.bind(P,"self "..args,fn,true)
  end
  local function start(self) return P.index(P.attr(self,"firstweekday"))%7 end
  local function set(self,n)
    P.write_attribute(self,"firstweekday",D.index(P,H.optional(n,0))%7)
    return P.none
  end
  bindMethod(base,"__init__","firstweekday",set)
  G.__getattr__=P.native(function(a,k)
    checkPositional(P, a, k, 1)
    local name=a[1]
    if name~="January" and name~="February" then P.fail("AttributeError",name) end
    local msg="The '"..name.."' attribute is deprecated, use '"..name:upper().."' instead"
    H.method(P.import_module("warnings",0),"warn",msg,P.builtins.DeprecationWarning)
    return name=="January" and 1 or 2
  end)
  for _,name in ipairs({"TextCalendar","HTMLCalendar"}) do
    local ns={}
    G["Locale"..name]=defineDictClass(P, "Locale"..name,{G[name]},ns)
    bindMethod(ns,"__init__","firstweekday locale",function(self,firstday,locale)
      if locale==nil or not P.truth(locale) then locale="C" end
      P.write_attribute(self,"locale",locale)
      return set(self,firstday)
    end)
  end
  bindMethod(base,"getfirstweekday","",start)
  bindMethod(base,"setfirstweekday","firstweekday",set)
  bindMethod(base,"iterweekdays","",function(self)
    local f=start(self)
    local a={}
    for i=0,6 do a[i+1]=(f+i)%7 end
    return H.call(P.builtins.iter,P.list(a))
  end)
  local function grid(self,year,month,kind,flat)
    year,month=D.index(P,year),D.index(P,month)
    local f=start(self)
    local rows=weeks(year,month,f)
    local ordinal=D.ordinal(year,month,1)-(D.ordinal(year,month,1)-1-f)%7
    local items={}
    local date
    if kind=="dates" then date=P.attr(P.import_module("datetime",0),"date") end
    for i,row in ipairs(rows) do
      for j,day in ipairs(row) do
        local weekday=(f+j-1)%7
        local v=day
        if kind=="days2" then v=P.tuple({day,weekday})
        elseif kind~="days" then
          local cellYear,cellMonth,cellDay=D.parts(ordinal)
          if date then v=H.call(date,cellYear,cellMonth,cellDay)
          elseif kind=="days3" then v=P.tuple({cellYear,cellMonth,cellDay})
          else v=P.tuple({cellYear,cellMonth,cellDay,weekday}) end
        end
        row[j]=v
        items[#items+1]=v
        ordinal=ordinal+1
      end
      rows[i]=P.list(row)
    end
    if flat then return H.call(P.builtins.iter,P.list(items)) end
    return P.list(rows)
  end
  for _,kind in ipairs({"days","days2","days3","days4","dates"}) do
    bindMethod(base,"itermonth"..kind,"year month",function(self,y,m) return grid(self,y,m,kind,true) end)
    if kind~="days3" and kind~="days4" then
      bindMethod(base,"month"..kind.."calendar","year month",function(self,y,m) return grid(self,y,m,kind) end)
      bindMethod(base,"year"..kind.."calendar","year width",function(self,y,width)
        local rows={}
        width=P.index(width or 3)
        if width<=0 then P.fail("ValueError", "range() arg 3 must not be zero") end
        for i=1,12,width do
          local group={}
          for j=i,i+math.min(width,13-i)-1 do group[#group+1]=grid(self,y,j,kind) end
          rows[#rows+1]=P.list(group)
        end
        return P.list(rows)
      end)
    end
  end
  local function title(y,m,withyear)
    m=D.index(P,m)
    check(m)
    return months[m+1]..(H.enabled(withyear) and " "..D.index(P,y) or "")
  end
  local function size(x,default,min)
    local n=math.max(P.index(H.optional(x,default)),min or 0)
    if n>100000 then P.fail("MemoryError") end
    return n
  end
  bindMethod(text,"formatmonth","theyear themonth w l",function(self,y,m,w,l)
    return month(D.index(P,y),D.index(P,m),size(w,2),size(l,1),start(self))
  end)
  bindMethod(text,"formatmonthname","theyear themonth width withyear",function(self,y,m,w,flag)
    return center(title(y,m,flag),size(w,0))
  end)
  bindMethod(text,"formatweekday","day width",function(self,d,w)
    w=size(w,0)
    local name=days[P.index(d)%7+1]
    return center(name:sub(1,w>=9 and w or math.min(w,3)),w)
  end)
  bindMethod(text,"formatweekheader","width",function(self,w)
    local out={}
    for day in P.iter(H.method(self,"iterweekdays")) do out[#out+1]=H.method(self,"formatweekday",day,w) end
    return table.concat(out," ")
  end)
  bindMethod(text,"formatday","day weekday width",function(self,d,wd,w)
    d=P.index(d)
    return center(d==0 and "" or string.format("%2d",d),size(w,0))
  end)
  bindMethod(text,"formatweek","theweek width",function(self,week,w)
    local out={}
    for pair in P.iter(week) do out[#out+1]=H.method(self,"formatday",P.get(pair,0),P.get(pair,1),w) end
    return table.concat(out," ")
  end)
  local function columns(items,width,spacing)
    local out={}
    for i,v in ipairs(items) do out[i]=center(v,width) end
    return table.concat(out,(" "):rep(spacing))
  end
  bindMethod(text,"formatyear","theyear w l c m",function(self,y,w,l,c,m)
    y=D.index(P,y)
    w,l,c,m=size(w,2,2),size(l,1,1),size(c,6,2),size(m,3,1)
    if (7*w+c)*m*l>1000000 then P.fail("MemoryError") end
    local width,sep=7*w+6,("\n"):rep(l)
    local lines={center(tostring(y),(width+c)*m-c)}
    for i=1,12,m do
      lines[#lines+1]=""
      local block={}
      for j=i,math.min(i+m-1,12) do
        local n=0
        for line in month(y,j,w,1,start(self),true):gmatch("([^\n]*)\n") do
          n=n+1
          block[n]=block[n] or {}
          block[n][j-i+1]=line
        end
      end
      for n,row in ipairs(block) do
        for col=1,math.min(m,13-i) do row[col]=row[col] or "" end
        if n==1 then
          for col,v in ipairs(row) do row[col]=v:gsub("^ +","") end
        else
          for col,v in ipairs(row) do row[col]=v..(" "):rep(width-#v) end
        end
        lines[#lines+1]=columns(row,width,c)
      end
    end
    for i,line in ipairs(lines) do lines[i]=line:gsub(" +$","") end
    return table.concat(lines,sep)..sep
  end)
  local function output(s)
    H.method(P.attr(P.import_module("sys",0),"stdout"),"write",s)
    return P.none
  end
  for _,name in ipairs({"week","month","year"}) do
    text["pr"..name]=P.native_method(function(a,k) return output(P.call(text["format"..name],a,k)) end)
  end
  for key,fn in pairs({calendar="formatyear",prcal="pryear",prweek="prweek",prmonth="prmonth",week="formatweek",weekheader="formatweekheader"}) do
    G[key]=P.native(function(a,k) return P.call(P.attr(H.call(G.TextCalendar,first),fn),a,k) end)
  end
  G.formatstring=D.bind(P,"cols colwidth spacing",function(cols,w,c)
    return columns(H.array(cols),size(w,20),size(c,6))
  end)
  G.format=P.native(function(a,k) return output(P.call(G.formatstring,a,k).."\n") end)

  html.cssclasses=P.list({"mon","tue","wed","thu","fri","sat","sun"})
  html.cssclasses_weekday_head=html.cssclasses
  html.cssclass_month_head,html.cssclass_month="month","month"
  html.cssclass_year_head,html.cssclass_year="year","year"
  html.cssclass_noday="noday"
  local function tabletag(cls)
    return '<table border="0" cellpadding="0" cellspacing="0" class="'..cls..'">\n'
  end
  local function heading(cols,cls,label)
    return '<tr><th colspan="'..cols..'" class="'..cls..'">'..label..'</th></tr>'
  end
  bindMethod(html,"formatmonthname","theyear themonth withyear",function(self,y,m,flag)
    return heading(7,P.attr(self,"cssclass_month_head"),title(y,m,flag))
  end)
  bindMethod(html,"formatweekday","day",function(self,d)
    local cls=P.get(P.attr(self,"cssclasses_weekday_head"),d)
    return '<th class="'..cls..'">'..P.get(G.day_abbr,d)..'</th>'
  end)
  bindMethod(html,"formatday","day weekday",function(self,d,wd)
    local cls,label=P.attr(self,"cssclass_noday"),"&nbsp;"
    if P.index(d)~=0 then cls,label=P.get(P.attr(self,"cssclasses"),wd),P.index(d) end
    return '<td class="'..cls..'">'..label..'</td>'
  end)
  bindMethod(html,"formatweek","theweek",function(self,week)
    local out={}
    for pair in P.iter(week) do out[#out+1]=H.method(self,"formatday",P.get(pair,0),P.get(pair,1)) end
    return "<tr>"..table.concat(out).."</tr>"
  end)
  bindMethod(html,"formatweekheader","",function(self)
    local out={}
    for day in P.iter(H.method(self,"iterweekdays")) do out[#out+1]=H.method(self,"formatweekday",day) end
    return "<tr>"..table.concat(out).."</tr>"
  end)
  bindMethod(html,"formatmonth","theyear themonth withyear",function(self,y,m,flag)
    local out={tabletag(P.attr(self,"cssclass_month")),H.method(self,"formatmonthname",y,m,H.enabled(flag)),"\n",
      H.method(self,"formatweekheader"),"\n"}
    for week in P.iter(H.method(self,"monthdays2calendar",y,m)) do
      out[#out+1]=H.method(self,"formatweek",week).."\n"
    end
    return table.concat(out).."</table>\n"
  end)
  bindMethod(html,"formatyear","theyear width",function(self,y,width)
    local w=size(width,3,1)
    local out={tabletag(P.attr(self,"cssclass_year")),heading(w,P.attr(self,"cssclass_year_head"),D.index(P,y))}
    for m=1,12 do
      if (m-1)%w==0 then out[#out+1]="<tr>" end
      out[#out+1]="<td>"..H.method(self,"formatmonth",y,m,false).."</td>"
      if m%w==0 or m==12 then out[#out+1]="</tr>" end
    end
    return table.concat(out).."</table>"
  end)
  bindMethod(html,"formatyearpage","theyear width css encoding",function(self,y,width,css,encoding)
    local enc=encoding and encoding~=P.none and encoding or "utf-8"
    if type(enc)~="string" then P.fail("TypeError", P.must_be("encoding","str",enc)) end
    local out={'<?xml version="1.0" encoding="'..enc..'"?>',
      '<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Strict//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd">',
      '<html>','<head>','<meta http-equiv="Content-Type" content="text/html; charset='..enc..'" />'}
    if css~=P.none then
      out[#out+1]='<link rel="stylesheet" type="text/css" href="'..H.optional(css,"calendar.css")..'" />'
    end
    out[#out+1]="<title>Calendar for "..D.index(P,y).."</title>"
    out[#out+1]="</head>\n<body>"
    out[#out+1]=H.method(self,"formatyear",y,width or 3).."</body>\n</html>\n"
    return H.method(table.concat(out,"\n"),"encode",enc)
  end)
  G.main=P.native(function(a,k)
    local argv=P.bind_slots(a,k,1,{args=1})[1]
    local parser=P.call(P.attr(P.import_module("argparse",0),"ArgumentParser"),{},{{"prog","calendar.py"}})
    local add=P.attr(parser,"add_argument")
    local int=P.builtins.int
    for _,v in ipairs({{"w","width",2},{"l","lines",1},{"c","spacing",6},{"m","months",3},{"f","first-weekday",0}}) do
      P.call(add,{"-"..v[1],"--"..v[2]},{{"type",int},{"default",v[3]}})
    end
    H.call(add,"-e","--encoding")
    H.call(add,"-L","--locale")
    P.call(add,{"-t","--type"},{{"choices",P.list({"html","text"})},{"default","text"}})
    P.call(add,{"--css"},{{"default","calendar.css"}})
    for _,name in ipairs({"year","month"}) do P.call(add,{name},{{"type",int},{"nargs","?"}}) end
    local opts=H.method(parser,"parse_args",argv)
    local function opt(name) return P.attr(opts,name) end
    local year,mon=opt("year"),opt("month")
    if year==P.none then year=os.date("*t").year end
    if opt("locale")~=P.none then H.method(parser,"error","locale selection is unsupported") end
    local data
    if opt("type")=="html" then
      if mon~=P.none then H.method(parser,"error","HTML output requires a whole year") end
      local cal=H.call(G.HTMLCalendar,opt("first_weekday"))
      data=H.method(cal,"formatyearpage",year,3,opt("css"),opt("encoding"))
    else
      local cal=H.call(G.TextCalendar,opt("first_weekday"))
      if mon~=P.none then data=H.method(cal,"formatmonth",year,mon,opt("width"),opt("lines"))
      else data=H.method(cal,"formatyear",year,opt("width"),opt("lines"),opt("spacing"),opt("months")) end
      if opt("encoding")==P.none then return output(data) end
      data=H.method(data,"encode",opt("encoding"))
    end
    local stream=P.attr(P.import_module("sys",0),"stdout")
    H.method(P.attr(stream,"buffer"),"write",data)
    return P.none
  end)
  local exports={}
  local names="IllegalMonthError IllegalWeekdayError setfirstweekday firstweekday isleap leapdays weekday monthrange "..
    "monthcalendar prmonth month prcal calendar timegm month_name month_abbr day_name day_abbr Calendar TextCalendar "..
    "HTMLCalendar LocaleTextCalendar LocaleHTMLCalendar weekheader Day Month"
  for name in names:gmatch("%S+") do exports[#exports+1]=name end
  for _,name in ipairs(months) do
    if name~="" then exports[#exports+1]=name:upper() end
  end
  for _,name in ipairs(days) do exports[#exports+1]=name:upper() end
  G.__all__=P.list(exports)
end
return M
