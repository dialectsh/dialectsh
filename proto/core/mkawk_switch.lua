-- SPDX-License-Identifier: MIT
-- Reuse the parser's WHILE header and BREAK statement productions.
-- A switch header retains its expression without converting it to a
-- condition. A label carries a literal and ends at the colon.
local edit = ...
edit('lex.c', 'int word(char *w)', [[
_Thread_local int awk_switch_depth;

static int awk_nonblank(void)
{
    while (peek() == ' ' || peek() == '\t')
        input();
    return peek();
}

static Node *awk_case_label(bool other)
{
    Node *literal = NIL;
    if (!other) {
        int c = awk_nonblank();
        bool negative = c == '-';
        if (negative || c == '+') {
            input();
            c = awk_nonblank();
        }
        if (c == '/') {
            // Use the typed regexp lexer so the case is matched against
            // the switch value instead of being evaluated against $0.
            unput('@');
        } else if (c != '"' && c != '@' && c != '.' && !isdigit(c)) {
            FATAL("case requires a literal constant");
        }
        int token = yylex();
        if (token != NUMBER && token != STRING)
            FATAL("invalid case constant");
        literal = celltonode(yylval.cp, CCON);
        if (negative) {
            if (token != NUMBER)
                FATAL("expected a number after minus");
            literal = op1(UMINUS, literal);
        }
    }
    if (awk_nonblank() != ':')
        FATAL("missing colon after switch label");
    input();
    unput(';');
    return node1(BREAK, literal);
}

int word(char *w)]], 1)
edit('lex.c', 'if (!strcmp(w, "BEGINFILE")', [[if (!strcmp(w, "switch") && awk_nonblank() == '(') {
        yylval.i = -1;
        RET(WHILE);
    }
    if (awk_switch_depth && (!strcmp(w, "case") || !strcmp(w, "default"))) {
        yylval.p = awk_case_label(*w == 'd');
        RET(BREAK);
    }
    if (!strcmp(w, "BEGINFILE")]], 1)
edit('lex.c', 'case FUNC:', [[case BREAK:
            yylval.p = NIL;
            RET(BREAK);
        case FUNC:]], 1)
edit('lex.c', 'return binsearch(s, keywords,', [[if (!strcmp(s, "switch") || !strcmp(s, "case") || !strcmp(s, "default"))
        return true;
    return binsearch(s, keywords,]], 1)
edit('awkgram.tab.c', '_Thread_local int\tinloop', 'extern _Thread_local int awk_switch_depth;\n_Thread_local int\tinloop', 1)
edit('awkgram.tab.c', 'if (!inloop) SYNTAX("continue', 'if (inloop <= awk_switch_depth) SYNTAX("continue', 1)
edit('awkgram.tab.c', 'stat1(BREAK, NIL)', 'stat1(BREAK, (yyvsp[-1].p))', 1)
edit('awkgram.tab.c', '/* while: WHILE \'(\' pattern rparen  */\n#line 459 "awkgram.y"\n                                        { (yyval.p) = notnull((yyvsp[-1].p)); }',
[[/* while: WHILE '(' pattern rparen  */
    {
        if (yyvsp[-3].i == -1) {
            awk_switch_depth++;
            yyval.p = op1(WHILE, yyvsp[-1].p);
        } else {
            yyval.p = notnull(yyvsp[-1].p);
        }
    }]], 1)
edit('awkgram.tab.c', '--inloop; (yyval.p) = stat2(WHILE, (yyvsp[-2].p), (yyvsp[0].p));', [[
        --inloop;
        Node *header = yyvsp[-2].p;
        if (header && header->nobj == WHILE) {
            awk_switch_depth--;
            Node *first = yyvsp[0].p;
            if (first && (first->nobj != BREAK || !first->narg[0]))
                SYNTAX("expected a switch label");
            bool other = false;
            for (Node *p = yyvsp[0].p; p; p = p->nnext) {
                if (p->nobj == BREAK && p->narg[0] && !p->narg[0]->narg[0]) {
                    if (other)
                        SYNTAX("duplicate default label");
                    other = true;
                }
            }
        }
        yyval.p = stat2(WHILE, header, yyvsp[0].p);
    ]], 1)

edit('run.c', 'case BREAK:\n\t\treturn(jbreak);', [[case BREAK:
        return a[0] ? True : jbreak;]], 1)
edit('run.c', 'Cell *whilestat(Node **a, int n)', [[
static Cell *awk_switch(Node *expr, Node *body)
{
    Cell *value = execute(expr);
    if (isarr(value))
        awk_array_error(value);
    Cell *key = copycell(value);
    tempfree(value);
    Node subject = {.ntype = NVALUE, .narg = {(Node *)key}};
    Node *start = NIL;
    for (Node *p = body; p; p = p->nnext) {
        if (p->nobj != BREAK || !p->narg[0])
            continue;
        Node *literal = p->narg[0]->narg[0];
        if (!literal) {
            start = p->nnext;
            continue;
        }
        bool matched;
        if (isvalue(literal) && (((Cell *)literal->narg[0])->tval & AWK_REGEXP)) {
            Cell *pattern = (Cell *)literal->narg[0];
            matched = awk_test(makedfa(pattern->sval, 0), getsval(key), match);
        } else {
            Node *parts[] = {&subject, literal};
            matched = istrue(relop(parts, EQ));
        }
        if (matched) {
            start = p->nnext;
            break;
        }
    }
    key->csub = CTEMP;
    tempfree(key);
    Cell *result = execute(start);
    return isbreak(result) ? True : result;
}

Cell *whilestat(Node **a, int n)]], 1)
edit('run.c', '/* while (a[0]) a[1] */\n{', [[/* while (a[0]) a[1] */
{
    if (a[0] && a[0]->nobj == WHILE)
        return awk_switch(a[0]->narg[0], a[1]);]], 1)
