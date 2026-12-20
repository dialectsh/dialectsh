-- SPDX-License-Identifier: MIT
-- Windows single byte mappings above ASCII. A dot marks an undefined byte.
local pages={}
local function page(name,chars)
  local forward,reverse={},{}
  local b=128
  for _,cp in utf8.codes(chars) do
    if cp~=46 then
      forward[b]=utf8.char(cp)
      reverse[cp]=string.char(b)
    end
    b=b+1
  end
  pages[name]={decode=forward,encode=reverse}
end
page("cp1250","€.‚.„…†‡.‰Š‹ŚŤŽŹ"..
  ".‘’“”•–—.™š›śťžź".." ˇ˘Ł¤Ą¦§¨©Ş«¬­®Ż".."°±˛ł´µ¶·¸ąş»Ľ˝ľż"..
  "ŔÁÂĂÄĹĆÇČÉĘËĚÍÎĎĐŃŇÓÔŐÖ×ŘŮÚŰÜÝŢß"..
  "ŕáâăäĺćçčéęëěíîďđńňóôőö÷řůúűüýţ˙")
local western="€.‚ƒ„…†‡ˆ‰Š‹Œ.Ž..‘’“”•–—˜™š›œ.žŸ"
for n=160,255 do western=western..utf8.char(n) end
page("cp1252",western)
return pages
