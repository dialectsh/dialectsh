// mod_sqlite_run.c - Lua module `dsql`: one step of a statement, and how what it did is undone.
// SPDX-License-Identifier: MIT
// A collation cannot tell SQLite that it failed: the statement goes on with an answer that is not the script's
// (core/mod_sqlite_cb.c xcoll), and may change the wrong row. So it must not take effect:
// - Without a transaction of the script it is refused when it commits (dsq_nocommit).
// - In one, a savepoint of the module is set before each statement that writes, if the connection has a collation. The
//   statement is not interrupted then, because SQLite answers that by undoing the whole transaction.
// - SQLite sets no savepoint while another statement that writes is halfway, which only one with RETURNING can be: it
//   makes all its changes before its first row. The rows it has left are read into memory first (readrest), so no two
//   such statements ever overlap on a connection with a collation. That also keeps clear of a fault of SQLite 3.54.1:
//   when one of two that overlap ends, and a savepoint was set before them, changes of the other can be lost.
// What is left is a signal, or the end of the script, while such a statement runs: that interrupts it, and SQLite undoes
// the transaction. The script may catch the signal's exception, and what it then writes would be committed one by one:
// so the connection stays "in a transaction" that takes nothing but ROLLBACK and reads (Db.lost).
#include <string.h>
#include <stdio.h>
#include "lua.h"
#include "lauxlib.h"
#include "sqlite3.h"
#include "mod_sqlite.h"
int vp_pending_sig(void);

int dsq_nocommit(void *d) {
  return ((Db *)d)->bad;
}
static int savepoint(Db *d, const char *verb, int n) {
  char q[64];
  snprintf(q, sizeof q, "%s dialectsh_%d", verb, n);
  return dsq_ownexec(d, q, 0);
}
void dsq_release(Db *d, int *sp) {
  if (*sp && d->db)
    savepoint(d, "RELEASE", *sp);
  *sp = 0;
}

// The statements that write and have rows left --------------------------------------------------
void dsq_unlink(Cur *c) {
  for (Cur **p = &c->d->half; c->linked && *p; p = &(*p)->next)
    if (*p == c) {
      *p = c->next;
      break;
    }
  c->linked = 0;
}
void dsq_droprow(Cur *c) {
  Row *r = c->rows;
  c->rows = r->next;
  for (int i = 0; i < c->ncol; i++)
    sqlite3_value_free(r->v[i]);
  sqlite3_free(r);
}
void dsq_droprows(Cur *c) {
  while (c->rows)
    dsq_droprow(c);
  sqlite3_free(c->err);
  c->err = NULL;
}
// the statement's row, behind those in memory
static int addrow(Cur *c) {
  size_t sz = sizeof(Row) + (size_t)c->ncol * sizeof(sqlite3_value *);
  Row *r = sqlite3_malloc64(sz), **p = &c->rows;
  if (!r)
    return SQLITE_NOMEM;
  memset(r, 0, sz);
  for (int i = 0; i < c->ncol; i++)
    if (!(r->v[i] = sqlite3_value_dup(sqlite3_column_value(c->st, i)))) {
      while (i--)
        sqlite3_value_free(r->v[i]);
      sqlite3_free(r);
      return SQLITE_NOMEM;
    }
  if (c->rows)
    p = &c->last->next;
  *p = c->last = r;
  return SQLITE_OK;
}
// the statement has ended with rc; its error is c's, and the connection's again (RELEASE cleared it)
static int ended(Db *d, Cur *c, int rc) {
  if (rc != SQLITE_OK)
    c->err = sqlite3_mprintf("%s", sqlite3_errmsg(d->db));
  dsq_release(d, &c->sp);
  if (rc != SQLITE_OK)
    sqlite3_set_errmsg(d->db, rc, c->err);
  return rc;
}
// Reads what c has left and ends it. Without memory, or at a signal, it stays as it is, with the rows read so far: the
// script can go on reading it. A statement that fails at its end (its commit does) reports that after its last row, and
// the statement that waits for it fails too, in case nobody reads on.
// (The script may have dropped c already, and the commit may run the collector, which takes c away: it is only queued
// then, Db.dead.)
static int readrest(Db *d, Cur *c) {
  int stop = SQLITE_OK;
  d->own++;
  int rc = c->unread ? SQLITE_ROW : sqlite3_step(c->st);
  while (rc == SQLITE_ROW) {
    c->unread = 1;
    if ((stop = addrow(c)) != SQLITE_OK)
      break;
    c->unread = 0;
    if (vp_pending_sig()) {
      stop = SQLITE_INTERRUPT;
      break;
    }
    rc = sqlite3_step(c->st);
  }
  d->own--;
  if (stop != SQLITE_OK) {
    sqlite3_set_errmsg(d->db, stop, NULL);
    return stop;
  }
  if (rc == SQLITE_DONE)
    c->changes = sqlite3_changes(d->db);
  sqlite3_stmt *st = c->st;
  c->st = NULL;
  int rc2 = sqlite3_finalize(st);
  return ended(d, c, rc == SQLITE_DONE ? SQLITE_OK : rc2 ? rc2 : rc);
}
// nobody can read c any more: it only ends
static int endrest(Db *d, Cur *c) {
  sqlite3_stmt *st = c->st;
  c->st = NULL;
  return ended(d, c, sqlite3_finalize(st));
}
static int readall(Db *d) {
  for (Cur *c = d->half; c; c = c->next)
    if (c->st && !c->busy) {
      int rc = c->closed || c->dropped ? endrest(d, c) : readrest(d, c);
      if (rc != SQLITE_OK)
        return rc;
    }
  return SQLITE_OK;
}
// a statement begins: with no transaction open, what the ended cursors did is committed, or it is undone and was told
static void settle(Db *d) {
  if (!d->half || !sqlite3_get_autocommit(d->db) || sqlite3_txn_state(d->db, NULL) == SQLITE_TXN_WRITE)
    return;
  for (Cur *c = d->half; c; c = c->next)
    if (!c->st)
      c->tx = 0;
}

// A transaction that is lost ---------------------------------------------------------------------
#define LOST "the transaction was rolled back when a statement in it was interrupted; end it with ROLLBACK"
static void lose(Db *d, int rc) {
  char *m = sqlite3_mprintf("%s (the transaction was rolled back)", sqlite3_errmsg(d->db));
  sqlite3_set_errmsg(d->db, rc, m);
  sqlite3_free(m);
  d->lost = 1;
  for (Cur *c = d->half; c; c = c->next)
    c->gone |= c->tx;
}
// the first word of a statement is one of those in list, which has a blank around each
static int word(const char *z, const char *list) {
  char w[16] = " ";
  size_t n = 1;
  while (*z && !sqlite3_strglob("[ \t\r\n\f;/-]*", z)) {
    if (z[0] == '-' && z[1] == '-')
      z += strcspn(z, "\n");
    else if (z[0] == '/' && z[1] == '*') {
      const char *e = strstr(z + 2, "*/");
      z = e ? e + 2 : z + strlen(z);
    } else
      z++;
  }
  for (; n < sizeof w - 2 && ((*z >= 'a' && *z <= 'z') || (*z >= 'A' && *z <= 'Z')); z++)
    w[n++] = (char)(*z & ~32);
  w[n++] = ' ';
  w[n] = 0;
  return n > 2 && strstr(list, w) != NULL;
}
static int refused(Db *d) {
  sqlite3_set_errmsg(d->db, SQLITE_ABORT, LOST);
  return SQLITE_ABORT;
}
// ROLLBACK after the transaction is lost: SQLite has none any more, so it gets one to end
static int endlost(Db *d, sqlite3_stmt *st) {
  dsq_ownexec(d, "BEGIN", 0);
  int rc = sqlite3_step(st);
  if (sqlite3_get_autocommit(d->db)) {
    d->lost = 0;
    return rc;
  }
  dsq_ownexec(d, "ROLLBACK", 0); // (it was ROLLBACK TO a savepoint, which is gone)
  return refused(d);
}

// One step ---------------------------------------------------------------------------------------
// sp: the statement's savepoint, kept while it gives rows
int dsq_step(lua_State *L, Db *d, sqlite3_stmt *st, int *sp) {
  int writes = !sqlite3_stmt_readonly(st) && !sqlite3_stmt_isexplain(st), fresh = !sqlite3_stmt_busy(st), rc;
  if (fresh && d->db)
    settle(d);
  if (fresh && d->db && d->lost) {
    if (word(sqlite3_sql(st), " ROLLBACK "))
      return endlost(d, st);
    if (writes || word(sqlite3_sql(st), " BEGIN COMMIT END SAVEPOINT RELEASE "))
      return refused(d);
  }
  if (fresh && writes && d->db && d->colls) {
    if ((rc = readall(d)) != SQLITE_OK)
      return rc;
    if (!sqlite3_get_autocommit(d->db)) {
      if ((rc = savepoint(d, "SAVEPOINT", ++d->nsp)) != SQLITE_OK)
        return rc;
      *sp = d->nsp;
    }
  }
  int intx = d->db && !sqlite3_get_autocommit(d->db);
  d->sp = *sp;
  rc = dsq_step0(L, d, st);
  d->sp = 0;
  int failed = d->bad || d->kept || vp_pending_sig();
  if (d->bad) {
    // its first row may be there: all its changes are made by then
    sqlite3_reset(st);
    if (*sp && d->db && (savepoint(d, "ROLLBACK TO", *sp) || savepoint(d, "RELEASE", *sp)))
      dsq_ownexec(d, "ROLLBACK", 0); // (it is rolled back already, unless the disk or the memory fails)
    *sp = 0;
    rc = SQLITE_ABORT;
  } else if (*sp && rc != SQLITE_ROW) {
    dsq_release(d, sp);
    if (rc != SQLITE_DONE)
      sqlite3_reset(st); // (the connection's error is the statement's again)
  }
  if (failed && intx && d->db && rc != SQLITE_ROW && rc != SQLITE_DONE && sqlite3_get_autocommit(d->db))
    lose(d, rc);
  return rc;
}
