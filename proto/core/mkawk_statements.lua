-- SPDX-License-Identifier: MIT
local edit = ...
-- An NVALUE has a Cell, no operation to dispatch as a statement.
edit('parse.c', 'a->ntype = NSTAT;', [[if (isvalue(a))
        return stat2(PASTAT, NIL, a);
    a->ntype = NSTAT;]], 1)

-- A braced statement can itself be a list. Cache its last node so
-- the next append doesn't overwrite the rest of the block.
edit('parse.c', 'prev_tail->nnext = b;\n\t\tprev_tail = b;', 'prev_tail->nnext = b;', 1)
edit('parse.c', 'prev_head = a;\n\t\tprev_tail = b;\n\t}', [[prev_head = a;
    }
    prev_tail = b;
    while (prev_tail->nnext)
        prev_tail = prev_tail->nnext;]], 1)
