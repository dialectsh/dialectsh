-- SPDX-License-Identifier: MIT
-- nohup COMMAND [ARG]...  (output not a terminal: runs the command; a terminal on 0/1/2 needs real nohup behaviour -> external)
-- Gap: SIGHUP is not set to ignored for external child processes (vp.spawn has no handler control).
local R,NAME=...
return {accepts=function(a) if #a<2 or a[2]:sub(1,1)=="-" then return false end return not (vp.isatty(0) or vp.isatty(1) or vp.isatty(2)) end,
  run=function(S,a)
    if #a<2 then vp.write(2,"nohup: missing operand\nTry 'nohup --help' for more information.\n") return 125 end
    if not R.resolve(S,a[2],"util") then vp.write(2,"nohup: failed to run command '"..a[2].."': No such file or directory\n") return 127 end
    if R.utilname then vp.realtrap(1,"i") end -- own process: really ignored
    local old=S.traps[1] S.traps[1]="" vp.trapmask(1,true,true) -- this strand ignores HUP while the command runs, as after exec
    local ok,st=pcall(R.exec,S,table.move(a,2,#a,1,{}),nil,"util")
    S.traps[1]=old vp.trapmask(1,old~=nil,old=="") if not ok then error(st,0) end return st end}
