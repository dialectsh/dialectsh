-- SPDX-License-Identifier: MIT
-- rt/starts.lua: the utilities that start a command their arguments, their environment or their input name, ours or the
-- host's program of that name: true, or a function (S, arguments, assignments before the command) that says whether
-- this call can. Untrusted, a call ours does not support is handed to the host's program only when it cannot (R.nohost,
-- lib/rt/policy.lua): the host's would start the host's bash, where the restricted mode does not reach. Named here is
-- what starts something; an option that may be an abbreviation of one counts, and so does a call that is not clear.
-- (Not here: a utility whose calls are never handed over, as split; and a program that the host's starts by its own
-- choice, as tar -z and file -z do: it is the system's, lib/rt/hostenv.lua.) t/policy-wrappers.sh compares this list
-- with its table and with the sources. MIT
local R = R
local C = R.need("calloptions")
local var, option, words = C.var, C.option, C.words
-- --force-local, for certain: a word that only looks like it may be the value of the option before it
-- (tar --exclude --force-local). Every option of GNU tar 1.35 and cpio 2.15 (--help; the other tars have no
-- --force-local) but those that start something, which are in TAR below
local TARLOCAL = {
  long = "force-local", value = "bCfFgHIKLNTVX", maybe = "", first = true, noshort = "AaBcdGhijJklmnOopPrRsStuUvwWxzZ",
  nolong = "absolute-names acls anchored append atime-preserve auto-compress backup block-number bzip2 catenate "
    .. "check-device check-links checkpoint clamp-mtime compare compress concatenate confirmation create "
    .. "delay-directory-restore delete dereference diff exclude-backups exclude-caches exclude-caches-all "
    .. "exclude-caches-under exclude-vcs exclude-vcs-ignores extract full-time get gunzip gzip hard-dereference help "
    .. "ignore-case ignore-command-error ignore-failed-read ignore-zeros incremental interactive "
    .. "keep-directory-symlink keep-newer-files keep-old-files list lzip lzma lzop no-acls no-anchored "
    .. "no-auto-compress no-check-device no-delay-directory-restore no-ignore-case no-ignore-command-error no-null "
    .. "no-overwrite-dir no-recursion no-same-owner no-same-permissions no-seek no-selinux no-unquote "
    .. "no-verbatim-files-from no-wildcards no-wildcards-match-slash no-xattrs null numeric-owner occurrence "
    .. "old-archive one-file-system one-top-level overwrite overwrite-dir portability posix preserve-order "
    .. "preserve-permissions read-full-records recursion recursive-unlink remove-files restrict same-order "
    .. "same-owner same-permissions seek selinux show-defaults show-omitted-dirs show-snapshot-field-ranges "
    .. "show-stored-names show-transformed-names skip-old-files sparse test-label to-stdout totals touch uncompress "
    .. "ungzip unlink-first unquote update usage utc verbatim-files-from verbose verify version wildcards "
    .. "wildcards-match-slash xattrs xz zstd",
  longvalue = "add-file after-date blocking-factor directory exclude exclude-from exclude-ignore exclude-ignore-recursive "
    .. "exclude-tag exclude-tag-all exclude-tag-under file files-from format group group-map hole-detection "
    .. "index-file label level listed-incremental mode mtime newer newer-mtime no-quote-chars owner owner-map "
    .. "pax-option quote-chars quoting-style record-size sort sparse-version starting-file strip-components suffix "
    .. "tape-length transform volno-file warning xattrs-exclude xattrs-include xform"
}
local CPIOLOCAL = {
  long = "force-local", value = C.CPIO.value, noshort = C.CPIO.noshort .. "f",
  nolong = C.CPIO.nolong .. " nonmatching", longvalue = C.CPIO.longvalue
}
-- an archive HOST:FILE, which tar and cpio reach through rsh or ssh: a word with a colon before any slash. One that
-- begins with "-" is an archive when the option before it may take a value; the value of another option (--mtime=12:00)
-- is none. t: the program's --force-local, before which such a word counts
local function remote(a, t)
  local sure = C.surely(a, t)
  -- (tar cbf 20 -h:x: the values of the first word's letters)
  local bare = t.first and a[2] and a[2]:match("^[^-]") and 2 + C.values(a[2], t.value .. t.maybe) or 0
  for i = 2, sure or #a do
    local x, before = a[i], a[i - 1]
    if x:match("^[^/]*:") then
      if x:sub(1, 1) ~= "-" or x:match("^%-%-[fF][^=]*=") or x:match("^%-%w*[fFIO]") then return true end
      if before:match("^%-%-[fF][^=]*$") or before:match("^%-%w*[fFIO]$") or i > 2 and i <= bare then return true end
    end
  end
  return false
end

local TAR = {
  long = "use-compress-program to-command checkpoint-action rsh-command rmt-command info-script new-volume-script "
    .. "multi-volume",
  short = "IFM", value = "bCfgKNTVX", maybe = "HL", whole = "checkpoint", first = true
}
local RG = {long = "pre hostname-bin", value = "ABCEMTdefgjmrt"}
local function only(t) return function(_, a) return option(a, t) end end

local M = {
  -- (system(), its pipes and -i's library: any program may have them)
  awk = true,
  -- (a server with CGI and modules, which its configuration names: ours serves one directory)
  httpd = true,
  env = true, nice = true, nohup = true, stdbuf = true, taskset = true, time = true, timeout = true, toybox = true,
  watch = true, xargs = true, sdiff = true,
  find = function(_, a)
    for i = 2, #a do
      if a[i]:match("^%-exec") or a[i]:match("^%-ok") then return true end
    end
    return false
  end,
  tar = function(S, a, assigns)
    local more = var(S, assigns, "TAR_OPTIONS")
    more = not more and {""} or words(more)
    local tape = var(S, assigns, "TAPE")
    if not more or remote({"", "-f", tape}, TARLOCAL) then return true end
    for _, call in ipairs({a, more, C.joined(more, a)}) do
      if option(call, TAR) or remote(call, TARLOCAL) then return true end
    end
    return false
  end,
  cpio = function(_, a) return option(a, {long = "rsh-command", value = C.CPIO.value}) or remote(a, CPIOLOCAL) end,
  rg = function(S, a, assigns) return var(S, assigns, "RIPGREP_CONFIG_PATH") ~= nil or option(a, RG) end,
  -- -T runs unzip, or what -TT names; a letter of -abc or of a value that may be one counts. (No list of its options
  -- with a value, which are many and have names of two letters: a "--" may be one)
  zip = function(S, a, assigns)
    local function tests(l)
      if not l then return true end
      for i = 2, #l do
        if l[i]:match("^%-[^-]*T") then return true end
      end
      return option(l, {long = "test unzip-command"})
    end
    for _, name in ipairs({"ZIPOPT", "ZIP"}) do
      local v = var(S, assigns, name)
      if v and tests(words(v)) then return true end
    end
    return tests(a)
  end,
  sort = only({long = "compress-program", value = "kStTo"}),
  -- (strip is found on PATH too)
  install = only({long = "strip strip-program", short = "s", value = "gmotS"}),
  -- the pager, the browser and groff, which options, variables and PATH name: only a call that prints where a page is
  -- starts none
  man = function(S, a, assigns)
    local where = false
    for i = 2, #a do
      local x = a[i]
      if x == "-w" or x == "-W" or x == "--where" or x == "--path" or x == "--location" or x == "--where-cat"
            or x == "--location-cat" then
        where = true
      elseif x:match("^%-") and x ~= "-a" and x ~= "--all" then
        return true
      end
    end
    return not where or var(S, assigns, "MANOPT") ~= nil
  end
}
return M
