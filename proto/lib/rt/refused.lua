-- SPDX-License-Identifier: MIT
-- rt/refused.lua: the utilities that make a hard link, a FIFO or a device file, which ours refuse under a policy and
-- untrusted (core/vp_open.c: vp_linkat, vp_mknod; tar and cpio before they touch the name): true, or a function (S,
-- arguments, assignments before the command) that says whether this call may make one. A call ours does not support is
-- then not handed to the host's program either, which would make it (R.nohost, lib/rt/policy.lua). An option that may
-- be an abbreviation counts, and so does a call that is not clear: whether a tree or an archive holds a link or a FIFO
-- is not looked at. (Not here: mknod, which is no utility of ours, and install, which makes only files and
-- directories.) t/policy-wrappers.tab has the cases. MIT
local R = R
local C = R.need("calloptions")
local var, option, words, surely = C.var, C.option, C.words, C.surely

-- (value: only letters that take one in every tar; -L and -H take none in bsdtar)
local TAR = {long = "extract get", short = "x", value = "bCfFgIKNTVX", maybe = "HL", first = true}
local CP = {long = "archive link recursive", short = "adlrR", value = "St"}
local SYMBOLIC = {
  long = "symbolic", short = "s", value = "St", noshort = "bdFfiLnPrTv",
  nolong = "backup directory force interactive logical no-dereference no-target-directory physical relative verbose"
}
local PASS = {long = "pass-through", short = "p", value = C.CPIO.value}
local EXTRACT = {long = "extract", short = "i", value = PASS.value}
local LIST = {
  long = "list", short = "t", value = PASS.value, noshort = C.CPIO.noshort, nolong = C.CPIO.nolong,
  longvalue = C.CPIO.longvalue
}
return {
  link = true, mkfifo = true,
  -- (to another file system it copies: a FIFO, and the names of one file as links)
  mv = true,
  ln = function(_, a) return not surely(a, SYMBOLIC) end,
  cp = function(_, a)
    -- (--preserve=links and =all, also as li, a or mode,links: files that are links of each other stay so)
    for i = 2, #a do
      local name, list = a[i]:match("^%-%-(p[^=]*)=(.*)$")
      if name and ("preserve"):sub(1, #name) == name and ("," .. list):find(",[al]") then return true end
    end
    return option(a, CP)
  end,
  tar = function(S, a, assigns)
    local more = var(S, assigns, "TAR_OPTIONS")
    more = not more and {""} or words(more)
    return not more or option(a, TAR) or option(more, TAR) or option(C.joined(more, a), TAR)
  end,
  cpio = function(_, a) return option(a, PASS) or option(a, EXTRACT) and not surely(a, LIST) end
}
