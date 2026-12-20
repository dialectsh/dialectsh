-- SPDX-License-Identifier: MIT
-- The built-in database: variables of origin "default" and suffix rules, as makefiles rely on them ($(CC),
-- $(COMPILE.c), `foo: foo.o`, `.c.o`). Built from what POSIX make specifies and what GNU make is observed to do for
-- C, C++, Fortran and assembler sources, parser generators and shell scripts; the rest of GNU's database (Pascal,
-- Modula-2, TeX, WEB, Texinfo, lint, RCS/SCCS, Emacs Lisp) is left out. GNU's own table is not copied (its order and
-- layout are not kept): each compiled language below gives its COMPILE.x and LINK.x and the rules using them.
local DEFAULTS = {
  CC = "cc", FC = "f77", CXX = "g++", CPP = "$(CC) -E", AS = "as", LD = "ld", AR = "ar", ARFLAGS = "-rv", RM = "rm -f",
  YACC = "yacc", LEX = "lex", ["YACC.y"] = "$(YACC) $(YFLAGS)", ["LEX.l"] = "$(LEX) $(LFLAGS) -t",
  OUTPUT_OPTION = "-o $@", ["PREPROCESS.S"] = "$(CPP) $(CPPFLAGS)",
}
-- compiled languages: suffix, compiler, its flags, the target variable, whether CPPFLAGS applies, the compile
-- command when it is not "compiler flags [CPPFLAGS] target -c", the suffix whose COMPILE/LINK it shares, how the
-- object is named (OUTPUT_OPTION or a plain -o $@)
local LANGS = {
  {sfx = "c", tool = "CC", flags = "CFLAGS", arch = "TARGET_ARCH", cpp = true},
  {sfx = "cc", tool = "CXX", flags = "CXXFLAGS", arch = "TARGET_ARCH", cpp = true},
  {sfx = "C", same = "cc"}, {sfx = "cpp", same = "cc"},
  {sfx = "f", tool = "FC", flags = "FFLAGS", arch = "TARGET_ARCH"},
  {sfx = "s", tool = "CC", flags = "ASFLAGS", arch = "TARGET_MACH", compile = "$(AS) $(ASFLAGS) $(TARGET_MACH)", plain = true},
  {sfx = "S", tool = "CC", flags = "ASFLAGS", arch = "TARGET_MACH", cpp = true, plain = true},
}
-- the known suffixes, in the order suffix rules are tried: what is linked, then the sources by language
local SUFFIXES = ".a .o .c .cc .C .cpp .s .S .f .y .l .sh"
-- built-in suffix rules: from, to ("" for none), recipe lines
local BUILTIN = {{".o", "", "$(LINK.o) $^ $(LOADLIBES) $(LDLIBS) -o $@"}}
DEFAULTS["LINK.o"] = "$(CC) $(LDFLAGS) $(TARGET_ARCH)"
for _, l in ipairs(LANGS) do
  local x = l.sfx
  if l.same then DEFAULTS["COMPILE." .. x], DEFAULTS["LINK." .. x] = "$(COMPILE." .. l.same .. ")", "$(LINK." .. l.same .. ")"
  else
    local pre = "$(" .. l.tool .. ") $(" .. l.flags .. ")" .. (l.cpp and " $(CPPFLAGS)" or "")
    DEFAULTS["COMPILE." .. x] = l.compile or pre .. " $(" .. l.arch .. ") -c"
    DEFAULTS["LINK." .. x] = pre .. " $(LDFLAGS) $(" .. l.arch .. ")" end
  local plain = l.plain
  BUILTIN[#BUILTIN + 1] = {"." .. x, "", "$(LINK." .. x .. ") $^ $(LOADLIBES) $(LDLIBS) -o $@"}
  BUILTIN[#BUILTIN + 1] = {"." .. x, ".o", "$(COMPILE." .. x .. ") " .. (plain and "-o $@" or "$(OUTPUT_OPTION)") .. " $<"}
end
for _, r in ipairs({{".S", ".s", "$(PREPROCESS.S) $< > $@"}, {".y", ".c", "$(YACC.y) $< ", "mv -f y.tab.c $@"},
  {".l", ".c", "@$(RM) $@ ", "$(LEX.l) $< > $@"}, {".sh", "", "cat $< >$@ ", "chmod a+x $@"}}) do BUILTIN[#BUILTIN + 1] = r end

-- A user pattern with the same target and input replaces the built-in rule.
-- In particular, declaring it without a recipe cancels that transformation.
local function rules(pos, suffixrules, patterns)
  local replaced = {}
  for _, r in ipairs(patterns) do
    if not r.targets[2] and r.prereqs[1] and not r.prereqs[2] and not r.order[1] then
      replaced[r.targets[1] .. "\0" .. r.prereqs[1]] = true
    end
  end
  local result = {}
  for k, x in ipairs(BUILTIN) do
    local from, to = x[1], x[2]
    if pos[from] and (to == "" or pos[to]) and not suffixrules[from .. to]
        and not replaced["%" .. to .. "\0%" .. from] then
      result[#result + 1] = {x, k}
    end
  end
  table.sort(result, function(p, q)
    if pos[p[1][1]] ~= pos[q[1][1]] then return pos[p[1][1]] < pos[q[1][1]] end
    return p[2] < q[2]
  end)
  return result
end

return {variables = DEFAULTS, suffixes = SUFFIXES, rules = rules}
