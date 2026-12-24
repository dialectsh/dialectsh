-- SPDX-License-Identifier: MIT
-- awk runs inside the shell's process, so a stack overflow would end the
-- whole session. Program text and regular expressions from data build trees
-- as deep as they are long: "1 && 1 && ..." and plain "aaaa" both do. Every
-- function that follows such a tree ends awk with an error in time.
local edit = ...

-- The lowest address the tree walkers may reach. It is computed once, so
-- that the check in execute() is one comparison. NULL: no known limit.
edit('proto.h', 'extern noreturn void GAWK_FATAL(const char *, ...) __attribute__((__format__(__printf__, 1, 2)));', [[
extern noreturn void GAWK_FATAL(const char *, ...) __attribute__((__format__(__printf__, 1, 2)));
extern _Thread_local char *awk_stack_floor;
static inline void awk_stack(const char *what)
{
    if ((char *)__builtin_frame_address(0) < awk_stack_floor)
        FATAL("%s too long or nested too deep", what);
}]], 1)
edit('main.c', 'int awk_main(int argc, char *argv[])\n{', [[_Thread_local char *awk_stack_floor;
int awk_main(int argc, char *argv[])
{
    size_t left = vp_stackleft();
    awk_stack_floor = left == (size_t)-1 ? NULL : (char *)__builtin_frame_address(0) - left + (512u<<10);]], 1)

-- A value is a leaf. Only operators and statements go deeper.
edit('run.c', 'proc = proctab[a->nobj-FIRSTTOKEN];', [[awk_stack("expression");
        proc = proctab[a->nobj-FIRSTTOKEN];]], 1)

for _, head in ipairs {
  'void penter(Node *p)\t/* set up parent pointers and leaf indices */\n{\n',
  'void freetr(Node *p)\t/* free parse tree */\n{\n',
  'int first(Node *p)\t/* collects initially active leaves of p into setvec */\n'
    .. '\t\t\t/* returns 0 if p matches empty string */\n{\n',
  'void follow(Node *v)\t/* collects leaves that can follow v into setvec */\n{\n',
  'void cfoll(fa *f, Node *v)\t/* enter follow set of each leaf of vertex v into lfollow[leaf] */\n{\n',
  'Node *primary(void)\n{\n',
  'Node *concat(Node *np)\n{\n',
  'Node *alt(Node *np)\n{\n',
  'Node *unary(Node *np)\n{\n',
} do
  edit('b.c', head, head .. '    awk_stack("regular expression");\n', 1)
end

-- Both of these scan the whole set of positions, cfoll() for each character
-- of the expression. A signal must be able to end that.
edit('b.c', '\t\tf->re[info(v)].ltype = type(v);', '\t\tvp_poll();\n\t\tf->re[info(v)].ltype = type(v);', 1)
edit('b.c', 'resize_state(f, s);\n\t/* compute positions', 'vp_poll();\n\tresize_state(f, s);\n\t/* compute positions', 1)
