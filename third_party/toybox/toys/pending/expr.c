/* expr.c - evaluate expression
 *
 * Copyright 2016 Google Inc.
 * Copyright 2013 Daniel Verkamp <daniel@drv.nu>
 *
 * http://pubs.opengroup.org/onlinepubs/9699919799/utilities/expr.html
 *
 * The web standard is incomplete (precedence grouping missing), see:
 * http://permalink.gmane.org/gmane.comp.standards.posix.austin.general/10141
 *
 * eval_expr() uses the recursive "Precedence Climbing" algorithm:
 *
 * Clarke, Keith. "The top-down parsing of expressions." University of London.
 * Queen Mary College. Department of Computer Science and Statistics, 1986.
 *
 * http://www.antlr.org/papers/Clarke-expr-parsing-1986.pdf
 *
 * Nice explanation and Python implementation:
 * http://eli.thegreenplace.net/2012/08/02/parsing-expressions-by-precedence-climbing

USE_EXPR(NEWTOY(expr, 0, TOYFLAG_USR|TOYFLAG_BIN|TOYFLAG_ARGFAIL(2)))

config EXPR
  bool "expr"
  default n
  help
    usage: expr ARG1 OPERATOR ARG2...

    Evaluate expression and print result. For example, "expr 1 + 2" prints "3".

    The supported operators are (grouped from highest to lowest priority):

      ( )    :    * / %    + -    != <= < >= > =    &    |

    Each constant and operator must be a separate command line argument.
    All operators are infix, requiring a value on each side of the operator.
    Operators of the same priority are evaluated left to right. Parentheses
    elevate the priority of expression they contain. The & and | operators
    are logical (not bitwise).

    All operators yield integers, and most operators expect integer arguments.
    Comparisons may alphabetically compare strings, logical operators treat a
    blank string as false and nonblank as true, and the regex operator
    (str : pattern) yields the initial number of matching bytes. (So
    "abc : ab" is 2, but "abc : bc" is 0.)

    Calling expr from a command shell requires a lot of \( or '*' escaping
    to avoid interpreting shell control characters, vs the shell's "$((1+6/3))".
*/

// TODO: int overflow checking

#define FOR_expr
#include "toys.h"

GLOBALS(
  char **tok, *delete;
)

// If s string, otherwise int.
struct value {
  char *s;
  long long i;
};

// Get the value as a string.
char *get_str(struct value *v)
{
  if (v->s) return v->s;
  else return xmprintf("%lld", v->i);
}

// Get the value as an integer and return 1, or return 0 on error.
int get_int(struct value *v, long long *ret)
{
  char *end;

  if (v->s) {
    // (dialectsh: a number out of range is an error, not a saturated one)
    errno = 0;
    *ret = strtoll(v->s, &end, 10); // base 10 or autodetect?
    if (*end || end == v->s || errno == ERANGE) return 0;
  } else *ret = v->i;

  return 1;
}

// A string of digits (maybe negative): an integer, maybe one too large
static int all_digits(char *s)
{
  if (!s) return 0;
  s += *s == '-';

  return *s && strspn(s, "0123456789") == strlen(s);
}

// Preserve the invariant that v.s is NULL when the value is an integer.
void assign_int(struct value *v, long long i)
{
  v->i = i;
  v->s = 0;
}

// Check if v is 0 or the empty string.
static int is_false(struct value *v)
{
  long long i;

  return v->s ? !*v->s || (get_int(v, &i) && !i) : !v->i;
}

// 'ret' is filled with a string capture or int match position.
static void re(char *target, char *pattern, struct value *ret)
{
  regex_t pat;
  regmatch_t m[2];

  xregcomp(&pat, pattern, 0);
  // must match at pos 0
  if (!regexec(&pat, target, 2, m, 0) && !m[0].rm_so) {
    // Return first parenthesized subexpression as string, or length of match
    if (pat.re_nsub>0) {
      ret->s = xmprintf("%.*s", (int)(m[1].rm_eo-m[1].rm_so), target+m[1].rm_so);
      free(TT.delete);
      TT.delete = ret->s;
    } else assign_int(ret, m[0].rm_eo);
  } else {
    if (pat.re_nsub>0) ret->s = "";
    else assign_int(ret, 0);
  }
  regfree(&pat);
}

// 4 different signatures of operators.  S = string, I = int, SI = string or
// int.
enum { SI_TO_SI = 1, SI_TO_I, I_TO_I, S_TO_SI };

enum { OR = 1, AND, EQ, NE, GT, GTE, LT, LTE, ADD, SUB, MUL, DIVI, MOD, RE };

// operators grouped by precedence
static struct op_def {
  char *tok;
  char prec, sig, op; // precedence, signature for type coercion, operator ID
} OPS[] = {
  // logical ops, precedence 1 and 2, signature SI_TO_SI
  {"|", 1, SI_TO_SI, OR  },
  {"&", 2, SI_TO_SI, AND },
  // comparison ops, precedence 3, signature SI_TO_I
  {"=", 3, SI_TO_I, EQ }, {"==", 3, SI_TO_I, EQ  }, {"!=", 3, SI_TO_I, NE },
  {">", 3, SI_TO_I, GT }, {">=", 3, SI_TO_I, GTE },
  {"<", 3, SI_TO_I, LT }, {"<=", 3, SI_TO_I, LTE },
  // arithmetic ops, precedence 4 and 5, signature I_TO_I
  {"+", 4, I_TO_I, ADD }, {"-",  4, I_TO_I, SUB },
  {"*", 5, I_TO_I, MUL }, {"/",  5, I_TO_I, DIVI }, {"%", 5, I_TO_I, MOD },
  // regex match, precedence 6, signature S_TO_SI
  {":", 6, S_TO_SI, RE },
  {NULL, 0, 0, 0}, // sentinel
};

void eval_op(struct op_def *o, struct value *ret, struct value *rhs)
{
  long long cmp, a, b, x = 0; // x = a OP b for ints.
  char *s, *t; // string operands

  switch (o->sig) {

  case SI_TO_SI:
    switch (o->op) {
    case OR:  if (is_false(ret)) {
        // (as GNU: 0 when both are null)
        if (is_false(rhs)) assign_int(ret, 0);
        else *ret = *rhs;
      }
      break;
    case AND: if (is_false(ret) || is_false(rhs)) assign_int(ret, 0); break;
    }
    break;

  case SI_TO_I:
    if (get_int(ret, &a) && get_int(rhs, &b)) { // both are ints
      cmp = (a > b) - (a < b);
    } else { // otherwise compare both as strings
      cmp = strcmp(s = get_str(ret), t = get_str(rhs));
      if (ret->s != s) free(s);
      if (rhs->s != t) free(t);
    }
    switch (o->op) {
    case EQ:  x = cmp == 0; break;
    case NE:  x = cmp != 0; break;
    case GT:  x = cmp >  0; break;
    case GTE: x = cmp >= 0; break;
    case LT:  x = cmp <  0; break;
    case LTE: x = cmp <= 0; break;
    }
    assign_int(ret, x);
    break;

  case I_TO_I:
    if (!get_int(ret, &a) || !get_int(rhs, &b)) {
      // (dialectsh: a number past 64 bits is refused, not saturated)
      if ((!get_int(ret, &a) && all_digits(ret->s))
          || (!get_int(rhs, &b) && all_digits(rhs->s))) goto big;
      error_exit("non-integer argument");
    }
    // (dialectsh: a result past 64 bits is refused, not wrapped)
    switch (o->op) {
    case ADD: if (__builtin_add_overflow(a, b, &x)) goto big; break;
    case SUB: if (__builtin_sub_overflow(a, b, &x)) goto big; break;
    case MUL: if (__builtin_mul_overflow(a, b, &x)) goto big; break;
    case DIVI: if (b == 0) error_exit("division by zero");
      if (b == -1 && a == LLONG_MIN) goto big;
      x = a / b; break;
    case MOD:  if (b == 0) error_exit("division by zero");
      x = b == -1 ? 0 : a % b; break;
    }
    assign_int(ret, x);
    break;
big:
    error_exit("result too large");

  case S_TO_SI: // op == RE
    s = get_str(ret);
    cmp = ret->s!=s; // ret overwritten by re so check now
    re(s, t = get_str(rhs), ret);
    if (cmp) free(s);
    if (rhs->s!=t) free(t);
    break;
  }
}

static void eval_expr(struct value *ret, int min_prec);
size_t vp_stackleft(void);

// dialectsh: GNU's string functions: a character is a UTF-8 sequence in a
// UTF-8 locale, else a byte. Byte offset of character n (0-based) of s.
static size_t expr_at(char *s, long long n)
{
  char *t = s;

  if (MB_CUR_MAX == 1) return n < strlen(s) ? n : strlen(s);
  while (*t && n) {
    t++;
    while ((*t&0xc0) == 0x80) t++;
    n--;
  }

  return t-s;
}

static long long expr_len(char *s)
{
  long long n = 0;

  if (MB_CUR_MAX == 1) return strlen(s);
  for (; *s; s++) n += (*s&0xc0) != 0x80;

  return n;
}

// Give invalid bytes their own entries just above the Unicode range.
static unsigned expr_next(char **s)
{
  unsigned cp;
  int len = utf8towc(&cp, *s, 4);

  if (len<1) {
    cp = 0x110000+(unsigned char)**s;
    len = 1;
  }
  *s += len;

  return cp;
}

// A primary: ( EXPR ), + TOKEN, length/match/index/substr, or a literal
static void eval_primary(struct value *ret)
{
  struct value a, b, c;
  char *op = *TT.tok, *s;
  long long i, j;

  // dialectsh: GNU's words
  if (!op) error_exit("syntax error: missing argument after '%s'", TT.tok[-1]);
  // dialectsh: each ( and each operand of a function takes a level of a
  // thread's stack: too many are an error, not a crash
  if (vp_stackleft() < 262144) error_exit("expression nested too deep");
  if (!strcmp(op, "(")) {
    TT.tok++;
    eval_expr(ret, 1);        // We're inside ( ), so min_prec = 1
    if (ret->s && !strcmp(ret->s, ")")) error_exit("empty ( )");
    if (!*TT.tok || strcmp(*TT.tok, ")"))
      error_exit("Expected ) @%td", TT.tok-toys.optargs);
    TT.tok++;

    return;
  }
  TT.tok++;
  if (!strcmp(op, "+") && *TT.tok) {
    ret->s = *TT.tok++;

    return;
  }
  if (*TT.tok && (!strcmp(op, "length") || !strcmp(op, "match")
      || !strcmp(op, "index") || !strcmp(op, "substr")))
  {
    eval_primary(&a);
    if (*op == 'l') return assign_int(ret, expr_len(get_str(&a)));
    eval_primary(&b);
    if (*op == 'm') {
      re(get_str(&a), get_str(&b), ret);

      return;
    }
    if (*op == 'i') {
      char *set = get_str(&b);
      unsigned char *bits;
      unsigned cp;

      s = get_str(&a);
      if (MB_CUR_MAX == 1) {
        i = strcspn(s, set);
        return assign_int(ret, s[i] ? i+1 : 0);
      }
      // Build the set once so long operands take linear time.
      bits = xzalloc((0x110000+256)/8);
      while (*set) {
        cp = expr_next(&set);
        bits[cp/8] |= 1<<(cp%8);
      }
      for (i = 1; *s; i++) {
        cp = expr_next(&s);
        if (bits[cp/8] & (1<<(cp%8))) {
          free(bits);
          return assign_int(ret, i);
        }
      }
      free(bits);
      return assign_int(ret, 0);
    }
    eval_primary(&c);
    s = get_str(&a);
    ret->s = "";
    if (get_int(&b, &i) && get_int(&c, &j) && i > 0 && j > 0
        && i <= expr_len(s))
    {
      s += expr_at(s, i-1);
      ret->s = xstrndup(s, expr_at(s, j));
    }

    return;
  }
  ret->s = op;  // simple literal, all values start as strings
}

// Recurive "Precedence Climbing" evaluation of compound expression, setting ret
static void eval_expr(struct value *ret, int min_prec)
{
  struct value rhs;

  // Everything is infix, so set ret to first value, handling parentheses
  eval_primary(ret);

  // Evaluate RHS and apply operator until precedence is too low.
  while (*TT.tok) {
    struct op_def *o = OPS;

    while (o->tok) { // Look up operator
      if (!strcmp(*TT.tok, o->tok)) break;
      o++;
    }
    if (!o->tok) break; // Not an operator (extra input will fail later)
    if (o->prec < min_prec) break; // Precedence too low, pop a stack frame
    TT.tok++;

    eval_expr(&rhs, o->prec + 1); // Evaluate RHS, with higher min precedence
    eval_op(o, ret, &rhs); // Apply operator, setting 'ret'
  }
}

void expr_main(void)
{
  struct value ret = {0};

  TT.tok = toys.optargs; // initialize global token
  // (dialectsh: a first -- ends the options, and no operand is GNU's error)
  if (*TT.tok && !strcmp(*TT.tok, "--")) TT.tok++;
  if (!*TT.tok) help_exit("missing operand");
  eval_expr(&ret, 1);
  if (*TT.tok) error_exit("syntax error: unexpected argument '%s'", *TT.tok);

  if (ret.s) printf("%s\n", ret.s);
  else printf("%lld\n", ret.i);

  toys.exitval = is_false(&ret);

  if (CFG_TOYBOX_FREE && TT.delete) free(TT.delete);
}
