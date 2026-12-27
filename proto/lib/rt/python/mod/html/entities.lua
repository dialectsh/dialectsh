-- SPDX-License-Identifier: MIT
-- Python imports html.entities for the names of HTML's characters.
local M = {}
-- The names of HTML 4.01 that need their semicolon in HTML 5; the others are those that do not.
local HTML4 = [[
fnof
Alpha Beta Gamma Delta Epsilon Zeta Eta Theta Iota Kappa Lambda Mu Nu Xi Omicron Pi Rho Sigma Tau Upsilon Phi Chi Psi
Omega alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigmaf sigma tau upsilon
phi chi psi omega thetasym upsih piv
bull hellip prime Prime oline frasl weierp image real trade alefsym
larr uarr rarr darr harr crarr lArr uArr rArr dArr hArr
forall part exist empty nabla isin notin ni prod sum minus lowast radic prop infin ang and or cap cup int there4 sim
cong asymp ne equiv le ge sub sup nsub sube supe oplus otimes perp sdot
lceil rceil lfloor rfloor lang rang loz spades clubs hearts diams
OElig oelig Scaron scaron Yuml circ tilde ensp emsp thinsp zwnj zwj lrm rlm
ndash mdash lsquo rsquo sbquo ldquo rdquo bdquo dagger Dagger permil lsaquo rsaquo euro
]]
-- HTML 5 gives these two other characters
local CHANGED = {lang = 0x2329, rang = 0x232a}

function M.init(P, G)
  local table5 = R.need("python/html_references").load()
  local names,keys = {},{}
  for name in HTML4:gmatch("%w+") do names[#names+1] = name end
  for name,text in pairs(table5.names) do
    keys[#keys+1] = name..";"
    if table5.short[name] then
      keys[#keys+1] = name
      -- (AMP and its like, a second name of the same character, came with HTML 5)
      if name == name:lower() or table5.names[name:lower()] ~= text then names[#names+1] = name end
    end
  end
  table.sort(keys,function(a,b)
    local x,y = a:lower(),b:lower()
    return x < y or x == y and a < b
  end)
  local html5 = P.dict()
  for _,key in ipairs(keys) do P.set(html5,key,table5.names[key:gsub(";","")]) end
  table.sort(names)
  local codes,back,defs = P.dict(),P.dict(),P.dict()
  for _,name in ipairs(names) do
    local code = CHANGED[name] or utf8.codepoint(table5.names[name])
    P.set(codes,name,code)
    P.set(back,code,name)
    P.set(defs,name,utf8.char(code))
  end
  G.html5,G.name2codepoint,G.codepoint2name,G.entitydefs = html5,codes,back,defs
  G.__all__ = P.list({"html5","name2codepoint","codepoint2name","entitydefs"})
end
return M
