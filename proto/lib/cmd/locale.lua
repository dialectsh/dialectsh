-- SPDX-License-Identifier: MIT
local R=...
local H=vp.libload(DSH_LIB.."/cmd/_misc.lua",_ENV)(R)
local categories="CTYPE NUMERIC TIME COLLATE MONETARY MESSAGES PAPER NAME ADDRESS TELEPHONE MEASUREMENT IDENTIFICATION"
return {run=function(S,a)
  if a[2]=="--version" then vp.write(1,"locale (dialectsh) "..R.VERSION.."\n") return 0 end
  if a[2]=="-a" or a[2]=="-av" or a[2]=="-va" or a[2]=="--all-locales" then
    local verbose=a[2]=="-av" or a[2]=="-va" or a[3]=="-v" or a[3]=="--verbose"
    local list={"C","POSIX"}
    for _,n in ipairs(vp.readdir("/usr/lib/locale") or {}) do
      if n~="C" and n~="POSIX" and vp.stat("/usr/lib/locale/"..n.."/LC_CTYPE") then list[#list+1]=n end
    end
    table.sort(list)
    if verbose then
      local fields={"title","source","address","contact","email","tel","fax","language","territory",
        "audience","application","abbreviation","revision","date"}
      for _,name in ipairs(list) do
        local path="/usr/lib/locale/"..name
        local data=H.read(path.."/LC_IDENTIFICATION")
        if data and #data>=8 then
          vp.write(1,("locale: %-15s directory: %s\n"):format(name,path)..("-"):rep(79).."\n")
          for i,key in ipairs(fields) do
            local pos=string.unpack("I4",data,9+(i-1)*4)+1
            local value=data:match("([^%z]*)",pos)
            if value and value~="" then vp.write(1,("%9s | %s\n"):format(key,value)) end
          end
          vp.write(1,"  codeset | "..(vp.codeset(name) or "").."\n\n")
        end
      end
    else vp.write(1,table.concat(list,"\n").."\n") end
    return 0
  end
  local lang,all=R.get(S,"LANG") or "",R.get(S,"LC_ALL") or ""
  local keywords={decimal_point=".",thousands_sep="",grouping="-1",int_curr_symbol="",
    currency_symbol="",mon_decimal_point="",mon_thousands_sep="",mon_grouping="-1",
    positive_sign="",negative_sign="",frac_digits="-1",int_frac_digits="-1"}
  keywords.charmap=vp.codeset(H.locale(S)) or "ANSI_X3.4-1968"
  local groups={
    LC_NUMERIC={"decimal_point","thousands_sep","grouping"},
    LC_MESSAGES={"yesexpr","noexpr","yesstr","nostr","messages-codeset"},
    LC_TIME={"abday","day","abmon","mon","am_pm","d_t_fmt","d_fmt","t_fmt","t_fmt_ampm","era",
      "era_year","era_d_fmt","alt_digits","era_d_t_fmt","era_t_fmt","time-era-num-entries",
      "time-era-entries","week-ndays","week-1stday","week-1stweek","first_weekday","first_workday",
      "cal_direction","timezone","date_fmt","time-codeset","alt_mon","ab_alt_mon"}}
  keywords["ctype-class-names"]="upper;lower;alpha;digit;xdigit;space;print;graph;blank;cntrl;punct;alnum"
  keywords.abday="Sun;Mon;Tue;Wed;Thu;Fri;Sat"
  keywords.day="Sunday;Monday;Tuesday;Wednesday;Thursday;Friday;Saturday"
  keywords.abmon="Jan;Feb;Mar;Apr;May;Jun;Jul;Aug;Sep;Oct;Nov;Dec"
  keywords.mon="January;February;March;April;May;June;July;August;September;October;November;December"
  keywords.alt_mon=keywords.mon
  keywords.ab_alt_mon=keywords.abmon
  keywords["messages-codeset"]=keywords.charmap
  keywords.am_pm="AM;PM"
  keywords.d_t_fmt="%a %b %e %H:%M:%S %Y"
  keywords.d_fmt="%m/%d/%y"
  keywords.t_fmt="%H:%M:%S"
  keywords.t_fmt_ampm="%I:%M:%S %p"
  keywords.date_fmt="%a %b %e %H:%M:%S %Z %Y"
  keywords.yesexpr="^[yY]" keywords.noexpr="^[nN]"
  keywords.yesstr="" keywords.nostr=""
  for _,key in ipairs(groups.LC_TIME) do if keywords[key]==nil then keywords[key]="" end end
  keywords["week-ndays"]="7" keywords["week-1stday"]="19971130"
  keywords["week-1stweek"]="4" keywords.first_weekday="1" keywords.first_workday="2"
  keywords.cal_direction="1" keywords["time-era-num-entries"]="0"
  keywords["time-codeset"]=keywords.charmap
  local keyed,category=false,false
  local first=2
  while a[first]=="-k" or a[first]=="-c" or a[first]=="-ck" or a[first]=="-kc" do
    keyed=keyed or a[first]:find("k")~=nil
    category=category or a[first]:find("c")~=nil
    first=first+1
  end
  if a[first] and (keywords[a[first]]~=nil or groups[a[first]]) then
    local function emit(key)
      local value=keywords[key]
      if value==nil then H.fail("locale: unknown keyword") end
      if keyed then
        if key=="ctype-class-names" then value=value:gsub(";", '";"') end
        local numeric=key=="grouping" or key:find("^week%-") or key=="first_weekday" or key=="first_workday"
          or key=="cal_direction" or key=="time-era-num-entries"
        value=key.."="..(numeric and value or '"'..value..'"')
      end
      vp.write(1,value.."\n")
    end
    for j=first,#a do
      local keys=groups[a[j]]
      if category then
        local cat=keys and a[j]
        if not cat then
          for name,items in pairs(groups) do
            for _,key in ipairs(items) do if key==a[j] then cat=name end end
          end
        end
        if cat then vp.write(1,cat.."\n") end
      end
      if keys then for _,key in ipairs(keys) do emit(key) end else emit(a[j]) end
    end
    return 0
  end
  if keywords[a[2]] then
    for i=2,#a do
      if keywords[a[i]]==nil then H.fail("locale: unknown name \""..a[i].."\"") end
      vp.write(1,keywords[a[i]].."\n")
    end
    return 0
  end
  if a[2] and a[2]:match("^%-[^-amckvV]") then
    H.fail("locale: invalid option -- '"..a[2]:sub(2,2).."'\nTry `locale --help' or `locale --usage' for more information.",64)
  end
  if a[2] and a[2]:match("^%-") then
    R.need("hints_util").refuse("locale",a[2],a[2]=="-V" and 64 or nil)
    H.fail("locale: unknown option or keyword")
  end
  if a[2] then H.fail("locale: unknown name \""..a[2].."\"") end
  vp.write(1,"LANG="..lang.."\n")
  local language=R.get(S,"LANGUAGE")
  vp.write(1,"LANGUAGE="..(language or "").."\n")
  for c in categories:gmatch("%S+") do
    local k="LC_"..c
    local value=R.get(S,k)
    if all~="" or not value or value=="" then
      value='"'..(all~="" and all or lang~="" and lang or "POSIX")..'"'
    end
    vp.write(1,k.."="..value.."\n")
  end
  vp.write(1,"LC_ALL="..all.."\n")
  return 0
end}
