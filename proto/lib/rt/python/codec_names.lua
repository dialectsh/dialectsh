-- SPDX-License-Identifier: MIT
local names={
  punycode="punycode",unicode_escape="unicode_escape",idna="idna",
  utf8="utf_8",utf_8="utf_8",utf="utf_8",u8="utf_8",cp65001="utf_8",
  utf_8_sig="utf_8_sig",
  utf7="utf_7",utf_7="utf_7",u7="utf_7",unicode_1_1_utf_7="utf_7",
  ascii="ascii",us_ascii="ascii",us="ascii",cp367="ascii",
  latin1="latin_1",latin_1="latin_1",iso88591="latin_1",iso8859_1="latin_1",iso_8859_1="latin_1",
  latin="latin_1",l1="latin_1",cp819="latin_1",
}
for _,n in ipairs({"1250","1252"}) do
  names["cp"..n]="cp"..n
  names["windows_"..n]="cp"..n
  names[n]="cp"..n
end
for _,n in ipairs({"16","32"}) do
  for _,prefix in ipairs({"utf","utf_"}) do
    names[prefix..n]="utf_"..n
    for _,suffix in ipairs({"le","be"}) do
      names[prefix..n..suffix]="utf_"..n.."_"..suffix
      names[prefix..n.."_"..suffix]="utf_"..n.."_"..suffix
    end
  end
end
for name,aliases in pairs(R.need("python/cjk_names")) do
  names[name]=name
  for alias in aliases:gmatch("%S+") do names[alias]=name end
end
return names
