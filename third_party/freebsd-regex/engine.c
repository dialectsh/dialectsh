/*-
 * SPDX-License-Identifier: BSD-3-Clause
 *
 * Copyright (c) 1992, 1993, 1994 Henry Spencer.
 * Copyright (c) 1992, 1993, 1994
 *	The Regents of the University of California.  All rights reserved.
 *
 * This code is derived from software contributed to Berkeley by
 * Henry Spencer.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 * 3. Neither the name of the University nor the names of its contributors
 *    may be used to endorse or promote products derived from this software
 *    without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE REGENTS AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL THE REGENTS OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.
 */

#include <stdbool.h>

/*
 * The matching engine and friends.  This file is #included by regexec.c
 * after suitable #defines of a variety of macros used herein, so that
 * different state representations can be used without duplicating masses
 * of code.
 */

#ifdef SNAMES
#define	dlongest sdlongest
#define	dlongest_in sdlongest_in
#define	dpiece sdpiece
#define	dbranches sdbranches
#define	dnull sdnull
#define	dgnuhow sdgnuhow
#define	dcheck sdcheck
#define	dchoose sdchoose
#define	dtake sdtake
#define	dalive sdalive
#define	plong splong
#define	pfits spfits
#define	dprefer sdprefer
#define	dissect_gnu sdissect_gnu
#define	stepback sstepback
#define	matcher	smatcher
#define	walk	swalk
#define	dissect	sdissect
#define	backref	sbackref
#define	step	sstep
#define	print	sprint
#define	at	sat
#define	match	smat
#endif
#ifdef LNAMES
#define	dlongest ldlongest
#define	dlongest_in ldlongest_in
#define	dpiece ldpiece
#define	dbranches ldbranches
#define	dnull ldnull
#define	dgnuhow ldgnuhow
#define	dcheck ldcheck
#define	dchoose ldchoose
#define	dtake ldtake
#define	dalive ldalive
#define	plong lplong
#define	pfits lpfits
#define	dprefer ldprefer
#define	dissect_gnu ldissect_gnu
#define	stepback lstepback
#define	matcher	lmatcher
#define	walk	lwalk
#define	dissect	ldissect
#define	backref	lbackref
#define	step	lstep
#define	print	lprint
#define	at	lat
#define	match	lmat
#endif
#ifdef UNAMES
#define	stepback ustepback
#define	dlongest udlongest
#define	dlongest_in udlongest_in
#define	dpiece udpiece
#define	dbranches udbranches
#define	dnull udnull
#define	dgnuhow udgnuhow
#define	dcheck udcheck
#define	dchoose udchoose
#define	dtake udtake
#define	dalive udalive
#define	plong uplong
#define	pfits upfits
#define	dprefer udprefer
#define	dissect_gnu udissect_gnu
#define	matcher	umatcher
#define	walk	uwalk
#define	dissect	udissect
#define	backref	ubackref
#define	step	ustep
#define	print	uprint
#define	at	uat
#define	match	umat
#endif
#ifdef MNAMES
#define	dlongest mdlongest
#define	dlongest_in mdlongest_in
#define	dpiece mdpiece
#define	dbranches mdbranches
#define	dnull mdnull
#define	dgnuhow mdgnuhow
#define	dcheck mdcheck
#define	dchoose mdchoose
#define	dtake mdtake
#define	dalive mdalive
#define	plong mplong
#define	pfits mpfits
#define	dprefer mdprefer
#define	dissect_gnu mdissect_gnu
#define	stepback mstepback
#define	matcher	mmatcher
#define	walk	mwalk
#define	dissect	mdissect
#define	backref	mbackref
#define	step	mstep
#define	print	mprint
#define	at	mat
#define	match	mmat
#endif

/* another structure passed up and down to avoid zillions of parameters */
struct match {
	struct re_guts *g;
	int eflags;
	regmatch_t *pmatch;	/* [nsub+1] (0 element unused) */
	const char *offp;	/* offsets work from here */
	const char *beginp;	/* start of string -- virtual NUL precedes */
	const char *endp;	/* end of string -- virtual NUL here */
	const char *coldp;	/* can be no match starting before here */
	const char **lastpos;	/* [nplus+1] */
	STATEVARS;
	states st;		/* current states */
	states fresh;		/* states for a fresh start */
	states tmp;		/* temporary */
	states empty;		/* empty set of states */
	states wlast;		/* dialectsh: the states a walk() ended with */
	states wopt;		/* dialectsh: dchoose()'s option's */
	mbstate_t mbs;		/* multibyte conversion state */
	struct rxcent *cache;	/* dialectsh: steps already taken (small states only), or NULL */
	unsigned char *ends;	/* dialectsh: walk() marks each end of a match here, from endsbase */
	const char *endsbase;
	const char *stk;	/* dialectsh: the stack at matcher(), for backref()'s depth */
	size_t stklim;		/* dialectsh: how much of it backref() may take */
	int deep;		/* dialectsh: backref() went too deep or too long: REG_ESPACE */
	unsigned long work;	/* dialectsh: backref() calls in this regexec */
	/* dialectsh: dissect_gnu() */
	const char **itst;	/* [nstates] at an O_PLUS: where its pass began, or NULL */
	sopno *opts;		/* [nstates] dchoose()'s options */
	const sopno *inits;	/* walk() starts in these states (ninits of them) instead of startst */
	int ninits;
	const char *itsp;	/* where that walk starts */
	size_t walked;		/* work in this regexec: bytes walked (and each walk) times the states stepped */
	size_t budget;		/* dissect_gnu() gives up past this */
	sopno lastpar;		/* the last OLPAREN or ORPAREN */
	int wdead;		/* walk() ended with no state left */
	unsigned char *itmust;	/* [nstates] at an O_PLUS: its pass is not the first, and must match something */
	int strict;		/* dchoose(): itmust holds (a branch that can match nothing through a *) */
	unsigned char *ofl;	/* [nstates] dchoose()'s options' DNULL and DSTAR */
	const char *passsp;	/* where the pass of the innermost loop being read began */
	int passmust;		/* and that it is not the loop's first */
	sopno *npar;		/* [nstates+1] how many OLPARENs come before each sop */
	unsigned char *gends;	/* plong()'s ends, from gstart */
	const char *gstart;
};

#ifndef DNULL
#define	DNULL	1	/* dialectsh: dchoose()'s option can match nothing */
#define	DSTAR	2	/* through a * */
#endif

/* ========= begin header generated by ./mkh ========= */
#ifdef __cplusplus
extern "C" {
#endif

/* === engine.c === */
static int matcher(struct re_guts *g, const char *string, size_t nmatch, regmatch_t pmatch[], int eflags, struct rxcent *cache);
static const char *dlongest(struct match *m, const char *sp, const char *stop, sopno ss, sopno es, sopno stopst);
static const char *dlongest_in(struct match *m, const char *sp, const char *stop, sopno ssub, sopno esub, sopno es, sopno stopst);
static const char *dissect(struct match *m, const char *start, const char *stop, sopno startst, sopno stopst);
static const char *dissect_gnu(struct match *m, const char *start, const char *stop, sopno startst, sopno stopst);
static const char *dprefer(struct match *m, const char *sp, const char *stop, sopno ss0, sopno es0);
static int pfits(struct match *m, const char *sp, const char *e, const char *stop, sopno ss, sopno es);
static const char *plong(struct match *m, const char *sp, const char *stop, sopno ss, sopno es);
static int dchoose(struct match *m, const char *sp, const char *stop, sopno *opts, sopno *ends, const unsigned char *fl, int n);
static int dtake(struct match *m, const char *sp, const char *stop, const sopno *opts, int n);
static int dalive(struct match *m, const char *sp, const char *stop, sopno opt);
static sopno dpiece(struct match *m, sopno ss);
static int dbranches(struct match *m, sopno ss, sopno *opts, sopno *ends);
static int dnull(struct match *m, sopno ss, sopno es);
static int dgnuhow(struct match *m, sopno startst, sopno stopst);
static int dcheck(struct match *m, const char *sp, const char *stop, const char *lim, const sopno *inits, int n);
static const char *backref(struct match *m, const char *start, const char *stop, sopno startst, sopno stopst, sopno lev, int);
static const char *walk(struct match *m, const char *start, const char *stop, sopno startst, sopno stopst, bool fast);
static states step(struct re_guts *g, sopno start, sopno stop, states bef, wint_t ch, states aft, int sflags, const struct match *bm);
#define MAX_RECURSION	100
/*
 * dialectsh: backref() calls one regexec may make before it fails with REG_ESPACE: backtracking is exponential in the
 * worst case ((.*)+\1 on 27 bytes took 4.5 s, ten times more each 4 bytes). A call takes a few ns: this is a few
 * tenths of a second; the corpus, the suites and the benchmark's back-references stay far below it
 */
#ifndef RX_BACKREF_BUDGET
#define RX_BACKREF_BUDGET	100000000ul
#endif
#define	BOL	(OUT-1)
#define	EOL	(BOL-1)
#define	BOLEOL	(BOL-2)
#define	NOTHING	(BOL-3)
#define	BOW	(BOL-4)
#define	EOW	(BOL-5)
#define	BADCHAR	(BOL-6)
#define	NWBND	(BOL-7)
#define	NONCHAR(c)	((c) <= OUT)
/* sflags */
#define	SBOS	0x0001
#define	SEOS	0x0002

#ifdef REDEBUG
static void print(struct match *m, const char *caption, states st, int ch, FILE *d);
#endif
#ifdef REDEBUG
static void at(struct match *m, const char *title, const char *start, const char *stop, sopno startst, sopno stopst);
#endif
#ifdef REDEBUG
static const char *pchar(int ch);
#endif

#ifdef __cplusplus
}
#endif
/* ========= end header generated by ./mkh ========= */

#ifdef REDEBUG
#define	SP(t, s, c)	print(m, t, s, c, stdout)
#define	AT(t, p1, p2, s1, s2)	at(m, t, p1, p2, s1, s2)
#define	NOTE(str)	{ if (m->eflags&REG_TRACE) printf("=%s\n", (str)); }
#else
#define	SP(t, s, c)	/* nothing */
#define	AT(t, p1, p2, s1, s2)	/* nothing */
#define	NOTE(s)	/* nothing */
#endif

/*
 * Given a multibyte string pointed to by start, step back nchar characters
 * from current position pointed to by cur.
 */
static const char *
stepback(const char *start, const char *cur, int nchar)
{
	const char *ret;
	int wc, mbc;
	mbstate_t mbs;
	size_t clen;

	if (MB_CUR_MAX == 1)
		return ((cur - nchar) > start ? cur - nchar : NULL);

	/*
	 * dialectsh: back over one character as rx_prevc() reads it (rxport.h: a byte that is no UTF-8 is a character, so
	 * rx_mbrtowc never fails, and the loop of tries from one byte up stepped into the middle of é)
	 */
	(void)mbc; (void)mbs; (void)clen;
	ret = cur;
	for (wc = nchar; wc > 0; wc--) {
		const char *q;

		if (ret <= start)
			return (NULL);
		q = ret - 1;
		while (q > start && ret - q < 4 && ((unsigned char)*q & 0xC0) == 0x80)
			q--;
		if (rx_mbrtowc(NULL, q, (size_t)(ret - q), 0) == (size_t)(ret - q))
			ret = q;
		else
			ret--;
	}

	return (ret);
}

/*
 - matcher - the actual matching engine
 == static int matcher(struct re_guts *g, const char *string, \
 ==	size_t nmatch, regmatch_t pmatch[], int eflags);
 */
static int			/* 0 success, REG_NOMATCH failure */
matcher(struct re_guts *g,
	const char *string,
	size_t nmatch,
	regmatch_t pmatch[],
	int eflags,
	struct rxcent *cache)
{
	const char *endp;
	size_t i;
	struct match mv;
	struct match *m = &mv;
	const char *dp = NULL;
	const sopno gf = g->firststate+1;	/* +1 for OEND */
	const sopno gl = g->laststate;
	const char *start;
	const char *stop;
	/* Boyer-Moore algorithms variables */
	const char *pp;
	int cj, mj;
	const char *mustfirst;
	const char *mustlast;
	int *matchjump;
	int *charjump;

	/* simplify the situation where possible */
	if (g->cflags&REG_NOSUB)
		nmatch = 0;
	if (eflags&REG_STARTEND) {
		start = string + pmatch[0].rm_so;
		stop = string + pmatch[0].rm_eo;
	} else {
		start = string;
		stop = start + strlen(start);
	}
	if (stop < start)
		return(REG_INVARG);
	/* dialectsh: from a character boundary (rm_so may be inside one: toybox sed steps a byte after an empty match) */
	start = rx_align(string, start, stop);

	/* prescreening; this does wonders for this rather slow code */
	if (g->must != NULL && !(eflags&REG_ATSTART)) {	/* dialectsh: a search reads to the end */
		if (g->charjump != NULL && g->matchjump != NULL) {
			mustfirst = g->must;
			mustlast = g->must + g->mlen - 1;
			charjump = g->charjump;
			matchjump = g->matchjump;
			pp = mustlast;
			for (dp = start+g->mlen-1; dp < stop;) {
				/* Fast skip non-matches */
				while (dp < stop && charjump[(int)*dp])
					dp += charjump[(int)*dp];

				if (dp >= stop)
					break;

				/* Greedy matcher */
				/* We depend on not being used for
				 * for strings of length 1
				 */
				while (*--dp == *--pp && pp != mustfirst);

				if (*dp == *pp)
					break;

				/* Jump to next possible match */
				mj = matchjump[pp - mustfirst];
				cj = charjump[(int)*dp];
				dp += (cj < mj ? mj : cj);
				pp = mustlast;
			}
			if (pp != mustfirst)
				return(REG_NOMATCH);
		} else {
			for (dp = start; dp < stop; dp++)
				if (*dp == g->must[0] &&
				    stop - dp >= g->mlen &&
				    memcmp(dp, g->must, (size_t)g->mlen) == 0)
					break;
			if (dp == stop)		/* we didn't find g->must */
				return(REG_NOMATCH);
		}
	}

	/* match struct setup */
	m->g = g;
	m->eflags = eflags;
	m->pmatch = NULL;
	m->lastpos = NULL;
	m->cache = cache;
	m->ends = NULL;
	m->stk = (const char *)__builtin_frame_address(0);
	m->stklim = g->backrefs ? rx_stackleft() : 0;	/* dialectsh: only backref() needs it (getrlimit is a call) */
	m->deep = 0;
	m->work = 0;
	m->itst = NULL;
	m->ninits = 0;
	m->walked = 0;
	m->offp = string;
	m->beginp = string;	/* dialectsh: was start; ^ and \` only at string, and the character before start is seen */
	m->endp = stop;
	STATESETUP(m, 6);
	SETUP(m->st);
	SETUP(m->wlast);
	SETUP(m->wopt);
	SETUP(m->fresh);
	SETUP(m->tmp);
	SETUP(m->empty);
	CLEAR(m->empty);
	ZAPSTATE(&m->mbs);

	/* Adjust start according to moffset, to speed things up */
	if (dp != NULL && g->moffset > -1) {
		const char *nstart;

		nstart = stepback(start, dp, g->moffset);
		if (nstart != NULL)
			start = rx_align(start, nstart, stop);	/* dialectsh */
	}

	SP("mloop", m->st, *start);

	/* this loop does only one repetition except for backrefs */
	for (;;) {
		/* dialectsh: REG_ATSTART: one walk from start, which ends where no match can go on */
		m->coldp = start;
		endp = walk(m, start, stop, gf, gl, !(eflags&REG_ATSTART));
		if (endp == NULL) {		/* a miss */
			if (m->pmatch != NULL)
				free((char *)m->pmatch);
			if (m->lastpos != NULL)
				free((char *)m->lastpos);
			STATETEARDOWN(m);
			return(REG_NOMATCH);
		}
		if (nmatch == 0 && !g->backrefs)
			break;		/* no further info needed */

		/* where? */
		assert(m->coldp != NULL);
		while (!(eflags&REG_ATSTART)) {
			NOTE("finding start");
			endp = walk(m, m->coldp, stop, gf, gl, false);
			if (endp != NULL)
				break;
			/* dialectsh: a check, not an assert (NDEBUG): past the end walk() decoded with a negative length */
			if (m->coldp >= m->endp)
				goto nomatch;
			m->coldp += XMBRTOWC(NULL, m->coldp,
			    m->endp - m->coldp, &m->mbs, 0);
		}
		if (nmatch == 1 && !g->backrefs)
			break;		/* no further info needed */

		/* oh my, he wants the subexpressions... */
		if (m->pmatch == NULL)
			m->pmatch = (regmatch_t *)malloc((m->g->nsub + 1) *
							sizeof(regmatch_t));
		if (m->pmatch == NULL) {
			STATETEARDOWN(m);
			return(REG_ESPACE);
		}
		for (i = 1; i <= m->g->nsub; i++)
			m->pmatch[i].rm_so = m->pmatch[i].rm_eo = -1;
		if (!g->backrefs && !(m->eflags&REG_BACKR)) {
			NOTE("dissecting");
			dp = dissect_gnu(m, m->coldp, endp, gf, gl);
		} else {
			if (g->nplus > 0 && m->lastpos == NULL)
				m->lastpos = malloc(2 * (g->nplus+1) *	/* dialectsh: and after a pass */
						sizeof(const char *));
			if (g->nplus > 0 && m->lastpos == NULL) {
				free(m->pmatch);
				STATETEARDOWN(m);
				return(REG_ESPACE);
			}
			NOTE("backref dissect");
			dp = backref(m, m->coldp, endp, gf, gl, (sopno)0, 0);
		}
		if (m->deep)
			goto deep;
		if (dp != NULL)
			break;

		/* uh-oh... we couldn't find a subexpression-level match */
		assert(g->backrefs);	/* must be back references doing it */
		assert(g->nplus == 0 || m->lastpos != NULL);
		for (;;) {
			if (dp != NULL || endp <= m->coldp)
				break;		/* defeat */
			NOTE("backoff");
			endp = walk(m, m->coldp, endp-1, gf, gl, false);
			if (endp == NULL)
				break;		/* defeat */
			/* try it on a shorter possibility */
#ifndef NDEBUG
			for (i = 1; i <= m->g->nsub; i++) {
				assert(m->pmatch[i].rm_so == -1);
				assert(m->pmatch[i].rm_eo == -1);
			}
#endif
			NOTE("backoff dissect");
			dp = backref(m, m->coldp, endp, gf, gl, (sopno)0, 0);
			if (m->deep)
				goto deep;
		}
		assert(dp == NULL || dp == endp);
		if (dp != NULL)		/* found a shorter one */
			break;

		/* despite initial appearances, there is no match here */
		NOTE("false alarm");
		/* dialectsh: none after the end (()x|\1 on b went on past it: the assert is off) */
		if (m->coldp >= stop || (eflags&REG_ATSTART))
			goto nomatch;
		/* recycle starting later */
		start = m->coldp + XMBRTOWC(NULL, m->coldp,
		    stop - m->coldp, &m->mbs, 0);
		assert(start <= stop);
	}

	/* fill in the details if requested */
	if (nmatch > 0) {
		pmatch[0].rm_so = m->coldp - m->offp;
		pmatch[0].rm_eo = endp - m->offp;
	}
	if (nmatch > 1) {
		assert(m->pmatch != NULL);
		for (i = 1; i < nmatch; i++)
			if (i <= m->g->nsub)
				pmatch[i] = m->pmatch[i];
			else {
				pmatch[i].rm_so = -1;
				pmatch[i].rm_eo = -1;
			}
	}

	if (m->pmatch != NULL)
		free((char *)m->pmatch);
	if (m->lastpos != NULL)
		free((char *)m->lastpos);
	STATETEARDOWN(m);
	return(0);
deep:
	free((char *)m->pmatch);
	free((char *)m->lastpos);
	STATETEARDOWN(m);
	return(REG_ESPACE);
nomatch:
	free((char *)m->pmatch);
	free((char *)m->lastpos);
	STATETEARDOWN(m);
	return(REG_NOMATCH);
}

/*
 - dissect - figure out what matched what, no back references
 == static const char *dissect(struct match *m, const char *start, \
 ==	const char *stop, sopno startst, sopno stopst);
 */
static const char *		/* == stop (success) always */
dissect(struct match *m,
	const char *start,
	const char *stop,
	sopno startst,
	sopno stopst)
{
	int i;
	sopno ss;		/* start sop of current subRE */
	sopno es;		/* end sop of current subRE */
	const char *sp;		/* start of string matched by it */
	const char *stp;	/* string matched by it cannot pass here */
	const char *rest;	/* start of rest of string */
	const char *tail;	/* string unmatched by rest of RE */
	sopno ssub;		/* start sop of subsubRE */
	sopno esub;		/* end sop of subsubRE */
	const char *ssp;	/* start of string matched by subsubRE */
	const char *sep;	/* end of string matched by subsubRE */
	const char *oldssp;	/* previous ssp */
	const char *dp __unused;

	AT("diss", start, stop, startst, stopst);
	sp = start;
	for (ss = startst; ss < stopst; ss = es) {
		/* identify end of subRE */
		es = ss;
		switch (OP(m->g->strip[es])) {
		case OPLUS_:
		case OQUEST_:
			es += OPND(m->g->strip[es]);
			break;
		case OCH_:
			while (OP(m->g->strip[es]) != (sop)O_CH)
				es += OPND(m->g->strip[es]);
			break;
		}
		es++;

		/* figure out what it matched */
		switch (OP(m->g->strip[ss])) {
		case OEND:
			assert(nope);
			break;
		case OCHAR:
			sp += XMBRTOWC(NULL, sp, stop - sp, &m->mbs, 0);	/* dialectsh: was stop - start, read past stop */
			break;
		case OBOL:
		case OEOL:
		case OBOW:
		case OEOW:
		case OBOS:
		case OEOS:
		case OWBND:
		case ONWBND:
			break;
		case OANY:
		case OANYOF:
			sp += XMBRTOWC(NULL, sp, stop - sp, &m->mbs, 0);
			break;
		case OBACK_:
		case O_BACK:
			assert(nope);
			break;
		/* cases where length of match is hard to find */
		case OQUEST_:
			rest = dlongest(m, sp, stop, ss, es, stopst);
			ssub = ss + 1;
			esub = es - 1;
			/* did innards match? */
			if (walk(m, sp, rest, ssub, esub, false) != NULL) {
				dp = dissect(m, sp, rest, ssub, esub);
				assert(dp == rest);
			} else		/* no */
				assert(sp == rest);
			sp = rest;
			break;
		case OPLUS_:
			rest = dlongest(m, sp, stop, ss, es, stopst);
			ssub = ss + 1;
			esub = es - 1;
			ssp = sp;
			oldssp = ssp;
			for (;;) {	/* find last match of innards */
				sep = walk(m, ssp, rest, ssub, esub, false);
				if (sep == NULL || sep == ssp)
					break;	/* failed or matched null */
				oldssp = ssp;	/* on to next try */
				ssp = sep;
			}
			/* dialectsh: an empty last pass after a longer one does not count ((a*)* on aaa: \1 is aaa, POSIX and glibc) */
			if (sep == NULL || ssp != sp) {
				/* last successful match */
				sep = ssp;
				ssp = oldssp;
			}
			assert(sep == rest);	/* must exhaust substring */
			assert(walk(m, ssp, sep, ssub, esub, false) == rest);
			dp = dissect(m, ssp, sep, ssub, esub);
			assert(dp == sep);
			sp = rest;
			break;
		case OCH_:
			/*
			 * dialectsh: the first branch after which the rest can still match, at its longest, as glibc
			 * (and GNU sed, bash's =~): (http|https)(.*) on https://e gives \1 http. Was the longest
			 * alternative (POSIX's rule), which no GNU tool follows
			 */
			ssub = ss + 1;
			esub = ss + OPND(m->g->strip[ss]) - 1;
			assert(OP(m->g->strip[esub]) == OOR1);
			for (;;) {	/* find first matching branch */
				rest = dlongest_in(m, sp, stop, ssub, esub, es, stopst);
				if (rest != NULL)
					break;	/* the rest follows it */
				/* that one missed, try next one */
				assert(OP(m->g->strip[esub]) == OOR1);
				esub++;
				assert(OP(m->g->strip[esub]) == OOR2);
				ssub = esub + 1;
				esub += OPND(m->g->strip[esub]);
				if (OP(m->g->strip[esub]) == (sop)OOR2)
					esub--;
				else
					assert(OP(m->g->strip[esub]) == O_CH);
			}
			dp = dissect(m, sp, rest, ssub, esub);
			assert(dp == rest);
			sp = rest;
			break;
		case O_PLUS:
		case O_QUEST:
		case OOR1:
		case OOR2:
		case O_CH:
			assert(nope);
			break;
		case OLPAREN:
			i = OPND(m->g->strip[ss]);
			assert(0 < i && i <= m->g->nsub);
			m->pmatch[i].rm_so = sp - m->offp;
			break;
		case ORPAREN:
			i = OPND(m->g->strip[ss]);
			assert(0 < i && i <= m->g->nsub);
			m->pmatch[i].rm_eo = sp - m->offp;
			break;
		default:		/* uh oh */
			assert(nope);
			break;
		}
	}

	assert(sp == stop);
	return(sp);
}

/* dialectsh: by characters (rxport.h), and the string's ends count as non-word characters (glibc) */
#define	WBEFORE(m, sp)	(sp > m->beginp && ISWORD(rx_prevc(m->beginp, sp)))
#define	WAT(m, sp)	(sp < m->endp && ISWORD(rx_curc(sp, m->endp)))
#define	ISBOW(m, sp)	(WAT(m, sp) && !WBEFORE(m, sp))
/*
 * dialectsh: the longest match of ss..es from sp after which es..stopst matches up to stop. Was: walk to the longest
 * end, test the rest, and walk again to one byte less, quadratic in the line for \(.*\)=\(.*\); now one walk marks
 * every end, and the rest is tested from each, longest first
 */
static const char *
dlongest(struct match *m, const char *sp, const char *stop, sopno ss, sopno es, sopno stopst)
{
	unsigned char sbuf[256], *ends;
	size_t n = (size_t)(stop - sp) + 1;
	const char *rest, *stp;

	ends = n <= sizeof(sbuf) ? sbuf : malloc(n);
	if (ends == NULL) {
		for (stp = stop;;) {
			rest = walk(m, sp, stp, ss, es, false);
			assert(rest != NULL);
			if (walk(m, rest, stop, es, stopst, false) == stop)
				return (rest);
			stp = rest - 1;
		}
	}
	memset(ends, 0, n);
	m->ends = ends;
	m->endsbase = sp;
	rest = walk(m, sp, stop, ss, es, false);
	m->ends = NULL;
	assert(rest != NULL);
	for (; rest > sp; rest--)
		if (ends[rest - sp] && walk(m, rest, stop, es, stopst, false) == stop)
			break;
	if (ends != sbuf)
		free(ends);
	return (rest);
}
#define	ISEOW(m, sp)	(WBEFORE(m, sp) && !WAT(m, sp))

/*
 * dialectsh: the longest match of the branch ssub..esub from sp after which es..stopst (what follows the whole
 * alternation) matches up to stop, or NULL when there is none
 */
static const char *
dlongest_in(struct match *m, const char *sp, const char *stop, sopno ssub, sopno esub, sopno es, sopno stopst)
{
	unsigned char sbuf[256], *ends;
	size_t n = (size_t)(stop - sp) + 1;
	const char *rest, *stp;

	ends = n <= sizeof(sbuf) ? sbuf : malloc(n);
	if (ends == NULL) {
		for (stp = stop;;) {
			rest = walk(m, sp, stp, ssub, esub, false);
			if (rest == NULL)
				return (NULL);
			if (walk(m, rest, stop, es, stopst, false) == stop)
				return (rest);
			if (rest == sp)
				return (NULL);
			stp = rest - 1;
		}
	}
	memset(ends, 0, n);
	m->ends = ends;
	m->endsbase = sp;
	rest = walk(m, sp, stop, ssub, esub, false);
	m->ends = NULL;
	if (rest != NULL) {
		for (;; rest--) {
			if (ends[rest - sp] && walk(m, rest, stop, es, stopst, false) == stop)
				break;
			if (rest == sp) {
				rest = NULL;
				break;
			}
		}
	}
	if (ends != sbuf)
		free(ends);
	return (rest);
}

/*
 * dialectsh: which subexpression matched what, as glibc's regexec (GNU sed and grep, bash's =~) decides it. The match
 * is still POSIX's leftmost longest (matcher()); inside it the pattern is read from the left, each choice taking its
 * first option after which the rest can still match up to stop, as a backtracking matcher would: a ? or * takes its
 * group if it can, a loop repeats while a pass can match something more, an alternation takes its first branch that
 * fits ((a|ab)(.*) and (a|ab)?(.*) on ab: \1 a). Some of glibc's ways are kept: a pass that matches nothing ends its
 * loop (a later pass that would match nothing is not taken), an empty first branch is tried after the second
 * ((|+49)(.*) on +49123: \1 +49), and a loop's passes over an alternation with a branch that can match nothing are
 * chosen as dchoose() says. Was dissect() alone: every choice its longest (\1 ab), POSIX's rule, which no GNU tool
 * follows. dissect() still answers:
 * - when no choice can come out differently (no alternation, and no ?, * or + over a subexpression, before the last
 *   subexpression ends): this one is not tried;
 * - when this one has done twice the work the match itself took (bytes walked, each times the states stepped; every
 *   walk and check counts) and a little more: so the two together cost at most about three times what dissect() alone
 *   did, mostly much less
 */
static const char *
dissect_gnu(struct match *m, const char *start, const char *stop, sopno startst, sopno stopst)
{
	size_t ns = (size_t)m->g->nstates;
	const char *dp;
	size_t i;
	int how;

	m->itst = calloc(ns, sizeof(*m->itst));
	m->itmust = malloc(ns);
	m->ofl = malloc(ns);
	m->strict = 0;
	m->passsp = NULL;
	m->passmust = 0;
	m->opts = malloc(2 * ns * sizeof(*m->opts));
	m->npar = malloc((ns + 1) * sizeof(*m->npar));
	m->gends = NULL;
	m->gstart = start;
	dp = NULL;
	if (m->itst != NULL && m->itmust != NULL && m->ofl != NULL && m->opts != NULL && m->npar != NULL) {
		m->npar[0] = 0;
		m->lastpar = 0;
		for (i = 0; i < ns; i++) {
			m->npar[i + 1] = m->npar[i] + (OP(m->g->strip[i]) == OLPAREN);
			if (i >= (size_t)startst && i < (size_t)stopst &&
			    (OP(m->g->strip[i]) == OLPAREN || OP(m->g->strip[i]) == ORPAREN))
				m->lastpar = (sopno)i;
		}
		how = dgnuhow(m, startst, stopst);
		if (how > 0) {
			m->budget = 2 * m->walked + 1024 * (size_t)(stopst - startst);
			dp = dprefer(m, start, stop, startst, stopst);
		}
	}
	free(m->itst);
	free(m->itmust);
	free(m->ofl);
	free(m->opts);
	free(m->npar);
	free(m->gends);
	m->itst = NULL;
	m->gends = NULL;
	m->ninits = 0;
	if (dp != stop) {
		for (i = 1; i <= m->g->nsub; i++)
			m->pmatch[i].rm_so = m->pmatch[i].rm_eo = -1;
		dp = dissect(m, start, stop, startst, stopst);
	}
	return (dp);
}

/* dialectsh: where the piece of the pattern that starts at ss ends (a ?, * or + over it, an alternation, or one sop) */
static sopno
dpiece(struct match *m, sopno ss)
{
	sopno es = ss;

	switch (OP(m->g->strip[es])) {
	case OPLUS_:
	case OQUEST_:
		es += OPND(m->g->strip[es]);
		break;
	case OCH_:
		while (OP(m->g->strip[es]) != (sop)O_CH)
			es += OPND(m->g->strip[es]);
		break;
	}
	return (es + 1);
}

/*
 * dialectsh: the branches of the alternation at ss, in order: their first sops in opts[0..n), where each ends (an OOR1
 * or the O_CH) in opts[n..2n) once all are known; returns n
 */
static int
dbranches(struct match *m, sopno ss, sopno *opts, sopno *ends)
{
	sopno ssub = ss + 1, esub = ss + OPND(m->g->strip[ss]) - 1;
	int n = 0;

	for (;;) {
		opts[n] = ssub;
		ends[n++] = esub;
		if (OP(m->g->strip[esub]) == (sop)O_CH)
			return (n);
		esub++;
		ssub = esub + 1;
		esub += OPND(m->g->strip[esub]);
		if (OP(m->g->strip[esub]) == (sop)OOR2)
			esub--;
	}
}

/* dialectsh: whether ss..es can match nothing */
static int
dnull(struct match *m, sopno ss, sopno es)
{
	sopno es1, k, ke;

	for (; ss < es; ss = es1) {
		es1 = dpiece(m, ss);
		switch (OP(m->g->strip[ss])) {
		case OCHAR:
		case OANY:
		case OANYOF:
		case OBACK_:
			return (0);
		case OPLUS_:
			if (!dnull(m, ss + 1, es1 - 1))
				return (0);
			break;
		case OCH_:
			/* nullable when one branch is: each ends at an OOR1 or the O_CH */
			for (k = ss + 1;; k = ke + 1) {
				for (ke = k; OP(m->g->strip[ke]) != OOR1 && OP(m->g->strip[ke]) != (sop)O_CH; )
					ke = dpiece(m, ke);
				if (dnull(m, k, ke))
					break;
				if (OP(m->g->strip[ke]) == (sop)O_CH)
					return (0);
				ke++;	/* the OOR2 */
			}
			break;
		}
	}
	return (1);
}

/*
 * dialectsh: whether dissect_gnu() has anything to choose in startst..stopst that dissect() could choose otherwise: an
 * alternation, or a ?, * or + over a subexpression, before the last subexpression ends
 */
static int
dgnuhow(struct match *m, sopno startst, sopno stopst)
{
	sopno ss;

	for (ss = startst; ss < stopst && ss <= m->lastpar; ss++)
		switch (OP(m->g->strip[ss])) {
		case OCH_:
			return (1);
		case OQUEST_:
		case OPLUS_:
			if (m->npar[ss + OPND(m->g->strip[ss])] > m->npar[ss])
				return (1);
			break;
		}
	return (0);
}

/*
 * dialectsh: whether from any of the n states inits at sp the pattern can still match up to stop, read up to lim: 1 it
 * can (lim is stop), 0 it cannot, -1 not known yet (it still runs at lim)
 */
static int
dcheck(struct match *m, const char *sp, const char *stop, const char *lim, const sopno *inits, int n)
{
	const char *e;

	m->inits = inits;
	m->ninits = n;
	m->itsp = sp;
	e = walk(m, sp, lim, m->g->firststate + 1, m->g->laststate, false);
	m->ninits = 0;
	if (lim == stop)
		return (e == stop);
	return (m->wdead ? 0 : -1);
}

/*
 * dialectsh: whether to take the first of the n options (states, in order of preference) when the others are left:
 * 1 yes, 0 no (the pattern cannot match up to stop after it), -1 past the budget. It is taken when none of the others
 * can, or when at some point all the states they reach it reaches too. Both are read a stretch at a time, longer each
 * turn, until that is known: it mostly is within a few characters, where a check that succeeds walks to stop, so a long
 * line is not read once a choice. Under m->strict the first is checked so (an empty pass not taken), the others not
 */
static int
dtake(struct match *m, const char *sp, const char *stop, const sopno *opts, int n)
{
	const char *lim;
	size_t w;
	int strict = m->strict, r;

	for (w = 16;; w *= 8) {
		if (m->walked > m->budget)
			return (-1);
		lim = (size_t)(stop - sp) > w ? sp + w : stop;
		m->strict = strict;
		r = dcheck(m, sp, stop, lim, opts, 1);
		m->strict = 0;
		if (r == 0)
			return (0);
		if (lim == stop)
			return (1);
		if (n == 1)
			continue;
		ASSIGN(m->wopt, m->wlast);
		/* the others fail, or all they can reach at lim this one can too */
		if (dcheck(m, sp, stop, lim, opts + 1, n - 1) == 0 || SUBSET(m->wlast, m->wopt))
			return (1);
	}
}

/* dialectsh: whether the pattern can match up to stop after opt at sp (read as dtake() reads), -1 past the budget */
static int
dalive(struct match *m, const char *sp, const char *stop, sopno opt)
{
	const char *lim;
	size_t w;
	int r;

	for (w = 16;; w *= 8) {
		if (m->walked > m->budget)
			return (-1);
		lim = (size_t)(stop - sp) > w ? sp + w : stop;
		r = dcheck(m, sp, stop, lim, &opt, 1);
		if (r >= 0)
			return (r);
	}
}

/*
 * dialectsh: the first of the n options (states, in order of preference) after which the pattern can still match up to
 * stop, or -1 past the budget. One of them can (the caller is on such a path), so the last is not tried. For an
 * alternation's branches, ends (where each ends, kept in step) and fl (each one's DNULL and DSTAR) are given, and two
 * of glibc's ways are kept:
 * - at the start of a loop's later pass, a branch that can match nothing through a * is not taken to match nothing
 *   ((a*|b)*(.*) on ab: \1 b), though one that can through ? or an empty branch is (\1 a for (a?|b)*(.*));
 * - after a branch that can match nothing but cannot be taken at all, the branches left are tried last first
 *   ((a?|b|ba)*$ on ba: \1 ba)
 */
static int
dchoose(struct match *m, const char *sp, const char *stop, sopno *opts, sopno *ends, const unsigned char *fl, int n)
{
	int i, j, k, r, passed = 0;
	sopno t;

	for (i = 0; i < n; i++) {
		if (i == n - 1 && !passed)
			return (i);
		m->strict = fl != NULL && (fl[i] & DSTAR);
		r = dtake(m, sp, stop, opts + i, n - i);
		if (r != 0)
			return (r < 0 ? -1 : i);
		if (fl == NULL)
			continue;
		if (fl[i] & DSTAR) {
			/* passed over only for matching nothing here? */
			r = dalive(m, sp, stop, opts[i]);
			if (r < 0)
				return (-1);
			if (r > 0) {
				passed = 1;
				continue;
			}
		}
		/* (one that can through a * only in the loop's first pass) */
		if ((fl[i] & DNULL) && !((fl[i] & DSTAR) && m->passmust))
			for (k = i + 1, j = n - 1; k < j; k++, j--) {
				t = opts[k];
				opts[k] = opts[j];
				opts[j] = t;
				t = ends[k];
				ends[k] = ends[j];
				ends[j] = t;
				r = m->ofl[k];
				m->ofl[k] = m->ofl[j];
				m->ofl[j] = (unsigned char)r;
			}
	}
	/* only branches passed over for matching nothing were left: one of them, so */
	return (dchoose(m, sp, stop, opts, ends, NULL, n));
}

/*
 * dialectsh: whether the pattern goes on to match up to stop after ss..es matched sp..e, -1 past the budget. Read a
 * stretch at a time, as in dchoose(): it does when at some point it reaches all the states that the pattern from ss at
 * sp reaches (one of whose ways does)
 */
static int
pfits(struct match *m, const char *sp, const char *e, const char *stop, sopno ss, sopno es)
{
	const char *lim;
	size_t w;
	int r;

	for (w = 16;; w *= 8) {
		if (m->walked > m->budget)
			return (-1);
		lim = (size_t)(stop - e) > w ? e + w : stop;
		r = dcheck(m, e, stop, lim, &es, 1);
		if (r >= 0)
			return (r);
		ASSIGN(m->wopt, m->wlast);
		if (dcheck(m, sp, stop, lim, &ss, 1) != 0 && SUBSET(m->wlast, m->wopt))
			return (1);
	}
}

/*
 * dialectsh: the longest match of ss..es (a part with no subexpression in it) from sp after which the pattern can still
 * match up to stop, or NULL (none, or past the budget): what reading it from the left would take, as each piece in it is
 * a single character (or a copy of one). Its ends are marked in one buffer for the whole dissect_gnu(), cleared after
 * as far as they were marked
 */
static const char *
plong(struct match *m, const char *sp, const char *stop, sopno ss, sopno es)
{
	unsigned char *ends;
	const char *rest, *e0;
	int r;

	if (m->gends == NULL) {
		m->gends = calloc((size_t)(stop - m->gstart) + 1, 1);
		if (m->gends == NULL)
			return (NULL);
		m->walked += (size_t)(stop - m->gstart) / 16;
	}
	ends = m->gends + (sp - m->gstart);
	m->ends = ends;
	m->endsbase = sp;
	e0 = rest = walk(m, sp, stop, ss, es, false);
	m->ends = NULL;
	if (rest != NULL)
		for (;; rest--) {
			if (ends[rest - sp]) {
				r = pfits(m, sp, rest, stop, ss, es);
				if (r != 0) {
					if (r < 0)
						rest = NULL;
					break;
				}
			}
			if (rest == sp) {
				rest = NULL;
				break;
			}
		}
	if (e0 != NULL)
		memset(ends, 0, (size_t)(e0 - sp) + 1);
	return (rest);
}

/*
 * dialectsh: dissect_gnu()'s reading of ss0..es0 from sp, the pattern after es0 matching on up to stop: where it ends,
 * or NULL to give up
 */
static const char *
dprefer(struct match *m, const char *sp, const char *stop, sopno ss0, sopno es0)
{
	sopno ss, es, k;
	sopno opt[2];
	const char *p0, *pass0;
	regmatch_t sbuf[16], *save;
	size_t nsave;
	int i, j, n, paren, must0;

	for (ss = ss0; ss < es0; ss = es) {
		if (m->walked > m->budget)
			return (NULL);
		m->walked++;
		es = dpiece(m, ss);
		paren = m->npar[es] > m->npar[ss];
		/* no subexpression left in the pattern: the rest matches up to stop */
		if (ss > m->lastpar && es0 == m->g->laststate)
			return (stop);
		/* x? written as (x|) (regcomp's x{m,n}) with no subexpression in x: its longest */
		if (!paren && OP(m->g->strip[ss]) == OCH_ && OP(m->g->strip[es - 1]) == O_CH &&
		    OP(m->g->strip[es - 2]) == OOR2 && ss + OPND(m->g->strip[ss]) == es - 2) {
			sp = plong(m, sp, stop, ss, es);
			if (sp == NULL)
				return (NULL);
			continue;
		}

		switch (OP(m->g->strip[ss])) {
		case OCHAR:
		case OANY:
		case OANYOF:
			if (sp >= stop)
				return (NULL);
			sp += XMBRTOWC(NULL, sp, stop - sp, &m->mbs, 0);
			break;
		case OBOL:
		case OEOL:
		case OBOW:
		case OEOW:
		case OBOS:
		case OEOS:
		case OWBND:
		case ONWBND:
			break;
		case OQUEST_:
			if (!paren) {
				sp = plong(m, sp, stop, ss, es);
				break;
			}
			opt[0] = ss + 1;
			opt[1] = es;
			i = dchoose(m, sp, stop, opt, NULL, NULL, 2);
			if (i < 0)
				return (NULL);
			if (i == 0)
				sp = dprefer(m, sp, stop, ss + 1, es - 1);
			break;
		case OPLUS_:
			if (!paren) {
				sp = plong(m, sp, stop, ss, es);
				break;
			}
			/*
			 * the O_PLUS at es - 1 holds where each pass began: there a pass that matches nothing ends the
			 * loop, and after the first it is not taken at all ((a|)*(.*) on aa: \1 is the second a)
			 */
			k = es - 1;
			nsave = (size_t)m->g->nsub + 1;
			save = nsave <= 16 ? sbuf : malloc(nsave * sizeof(*save));
			if (save == NULL)
				return (NULL);
			m->itst[k] = sp;
			m->itmust[k] = 0;
			pass0 = m->passsp;
			must0 = m->passmust;
			for (n = 0;; n++) {
				p0 = sp;
				memcpy(save, m->pmatch, nsave * sizeof(*save));
				m->passsp = sp;
				m->passmust = n > 0;
				sp = dprefer(m, sp, stop, ss + 1, k);
				if (sp == NULL)
					break;
				if (sp == p0) {
					if (n > 0)
						memcpy(m->pmatch, save, nsave * sizeof(*save));
					break;
				}
				m->itst[k] = sp;
				m->itmust[k] = 1;
				opt[0] = ss + 1;
				opt[1] = es;
				i = dchoose(m, sp, stop, opt, NULL, NULL, 2);
				if (i < 0)
					sp = NULL;
				if (i != 0)
					break;
			}
			m->itst[k] = NULL;
			m->passsp = pass0;
			m->passmust = must0;
			if (save != sbuf)
				free(save);
			break;
		case OCH_:
			/* the branches' first states in order, where each ends, and whether it can match nothing */
			n = dbranches(m, ss, m->opts, m->opts + m->g->nstates);
			for (i = 0; i < n; i++) {
				m->ofl[i] = 0;
				if (dnull(m, m->opts[i], m->opts[m->g->nstates + i])) {
					m->ofl[i] = DNULL;
					for (k = m->opts[i]; k < m->opts[m->g->nstates + i]; k++)
						if (OP(m->g->strip[k]) == OPLUS_)
							m->ofl[i] = DNULL | DSTAR;
				}
			}
			/* an empty first branch comes after the second, as in glibc: (|a) prefers a */
			if (n >= 2 && OP(m->g->strip[ss + 1]) == OOR1) {
				m->opts[0] = m->opts[1];
				m->opts[1] = ss + 1;
				k = m->opts[m->g->nstates];
				m->opts[m->g->nstates] = m->opts[m->g->nstates + 1];
				m->opts[m->g->nstates + 1] = k;
				m->ofl[0] = m->ofl[1];
				m->ofl[1] = DNULL;
			}
			/*
			 * branches that cannot match here at all are left out, each read alone (cheaper than with the
			 * whole pattern's states, on a long alternation), as far as dchoose() first reads
			 */
			for (i = j = 0; i < n; i++) {
				const char *e0 = walk(m, sp, (size_t)(stop - sp) > 16 ? sp + 16 : stop,
				    m->opts[i], m->opts[m->g->nstates + i], false);

				if (e0 == NULL && m->wdead)
					continue;
				m->opts[j] = m->opts[i];
				m->opts[m->g->nstates + j] = m->opts[m->g->nstates + i];
				m->ofl[j++] = m->ofl[i];
			}
			if (j == 0)
				return (NULL);
			n = j;
			/* (glibc's ways with them only where a loop's pass begins) */
			i = dchoose(m, sp, stop, m->opts, m->opts + m->g->nstates, sp == m->passsp ? m->ofl : NULL, n);
			if (i < 0)
				return (NULL);
			sp = dprefer(m, sp, stop, m->opts[i], m->opts[m->g->nstates + i]);
			break;
		case OLPAREN:
			i = OPND(m->g->strip[ss]);
			m->pmatch[i].rm_so = sp - m->offp;
			break;
		case ORPAREN:
			i = OPND(m->g->strip[ss]);
			m->pmatch[i].rm_eo = sp - m->offp;
			break;
		default:	/* OBACK_ and the like: dissect() */
			return (NULL);
		}
		if (sp == NULL)
			return (NULL);
	}
	return (sp);
}

/*
 - backref - figure out what matched what, figuring in back references
 == static const char *backref(struct match *m, const char *start, \
 ==	const char *stop, sopno startst, sopno stopst, sopno lev);
 */
static const char *		/* == stop (success) or NULL (failure) */
backref(struct match *m,
	const char *start,
	const char *stop,
	sopno startst,
	sopno stopst,
	sopno lev,		/* PLUS nesting level */
	int rec)
{
	int i;
	sopno ss;		/* start sop of current subRE */
	const char *sp;		/* start of string matched by it */
	sopno ssub;		/* start sop of subsubRE */
	sopno esub;		/* end sop of subsubRE */
	const char *ssp;	/* start of string matched by subsubRE */
	const char *dp;
	size_t len;
	int hard;
	sop s;
	regoff_t offsave;
	cset *cs;
	wint_t wc;

	AT("back", start, stop, startst, stopst);
	/*
	 * dialectsh: backtracking recurses per repetition; past the stack rx_stackleft() allows the match fails with
	 * REG_ESPACE instead of overflowing the thread's stack
	 */
	if (m->deep || ++m->work > RX_BACKREF_BUDGET ||
	    (size_t)(m->stk - (const char *)__builtin_frame_address(0)) > m->stklim) {
		m->deep = 1;
		return (NULL);
	}
	sp = start;

	/* get as far as we can with easy stuff */
	hard = 0;
	for (ss = startst; !hard && ss < stopst; ss++)
		switch (OP(s = m->g->strip[ss])) {
		case OCHAR:
			if (sp == stop)
				return(NULL);
			sp += XMBRTOWC(&wc, sp, stop - sp, &m->mbs, BADCHAR);
			if (wc != OPND(s))
				return(NULL);
			break;
		case OANY:
			if (sp == stop)
				return(NULL);
			sp += XMBRTOWC(&wc, sp, stop - sp, &m->mbs, BADCHAR);
			if (wc == BADCHAR || RX_BAD(wc) || (wc == 0 && (m->g->cflags&REG_NONUL)))	/* dialectsh: NUL is a character (GNU sed, grep -a) */
				return (NULL);
			break;
		case OANYOF:
			if (sp == stop)
				return (NULL);
			cs = &m->g->sets[OPND(s)];
			sp += XMBRTOWC(&wc, sp, stop - sp, &m->mbs, BADCHAR);
			if (wc == BADCHAR || !RX_CHIN(cs, wc))
				return(NULL);
			break;
		case OBOS:
			if (sp == m->beginp && (m->eflags & REG_NOTBOL) == 0)
				{ /* yes */ }
			else
				return(NULL);
			break;
		case OEOS:
			if (sp == m->endp && (m->eflags & REG_NOTEOL) == 0)
				{ /* yes */ }
			else
				return(NULL);
			break;
		case OBOL:
			if ((sp == m->beginp && !(m->eflags&REG_NOTBOL)) ||
			    (sp > m->offp && sp < m->endp &&
			    *(sp-1) == '\n' && (m->g->cflags&REG_NEWLINE)))
				{ /* yes */ }
			else
				return(NULL);
			break;
		case OEOL:
			if ( (sp == m->endp && !(m->eflags&REG_NOTEOL)) ||
					(sp < m->endp && *sp == '\n' &&
						(m->g->cflags&REG_NEWLINE)) )
				{ /* yes */ }
			else
				return(NULL);
			break;
		case OWBND:
			if (ISBOW(m, sp) || ISEOW(m, sp))
				{ /* yes */ }
			else
				return(NULL);
			break;
		case ONWBND:
			if (WBEFORE(m, sp) == WAT(m, sp))
				{ /* yes, beginning/end of subject */ }
			else
				return(NULL);
			break;
		case OBOW:
			if (ISBOW(m, sp))
				{ /* yes */ }
			else
				return(NULL);
			break;
		case OEOW:
			if (ISEOW(m, sp))
				{ /* yes */ }
			else
				return(NULL);
			break;
		case O_QUEST:
		case O_CH:	/* dialectsh: the end of the last branch (OCH_ below) */
			break;
		case OOR1:	/* matches null but needs to skip */
			ss++;
			s = m->g->strip[ss];
			do {
				assert(OP(s) == OOR2);
				ss += OPND(s);
			} while (OP(s = m->g->strip[ss]) != (sop)O_CH);
			/* note that the ss++ gets us past the O_CH */
			break;
		default:	/* have to make a choice */
			hard = 1;
			break;
		}
	if (!hard) {		/* that was it! */
		if (sp != stop)
			return(NULL);
		return(sp);
	}
	ss--;			/* adjust for the for's final increment */

	/* the hard stuff */
	AT("hard", sp, stop, ss, stopst);
	s = m->g->strip[ss];
	switch (OP(s)) {
	case OBACK_:		/* the vilest depths */
		i = OPND(s);
		assert(0 < i && i <= m->g->nsub);
		if (m->pmatch[i].rm_eo == -1)
			return(NULL);
		assert(m->pmatch[i].rm_so != -1);
		len = m->pmatch[i].rm_eo - m->pmatch[i].rm_so;
		if (len == 0 && rec++ > MAX_RECURSION)
			return(NULL);
		assert(stop - m->beginp >= len);
		if (!(m->g->cflags & REG_ICASE) && sp > stop - len)
			return(NULL);	/* not enough left to match */
		ssp = m->offp + m->pmatch[i].rm_so;
		if (m->g->cflags & REG_ICASE) {
			/* dialectsh: the same text but for case, as glibc ((a)\1 matches aA, (.)\1 Σς): character by character, either case */
			const char *se = ssp + len;
			wint_t wc2;

			while (ssp < se) {
				if (sp >= stop)
					return(NULL);
				ssp += XMBRTOWC(&wc, ssp, se - ssp, &m->mbs, BADCHAR);
				sp += XMBRTOWC(&wc2, sp, stop - sp, &m->mbs, BADCHAR);
				if (wc != wc2 && towlower(wc) != towlower(wc2) && towupper(wc) != towupper(wc2))
					return(NULL);
			}
			if (sp > stop)
				return(NULL);
		} else {
			if (memcmp(sp, ssp, len) != 0)
				return(NULL);
			sp += len;
		}
		while (m->g->strip[ss] != (sop)SOP(O_BACK, i))
			ss++;
		return(backref(m, sp, stop, ss+1, stopst, lev, rec));
	case OQUEST_:		/* to null or not */
		dp = backref(m, sp, stop, ss+1, stopst, lev, rec);
		if (dp != NULL)
			return(dp);	/* not */
		return(backref(m, sp, stop, ss+OPND(s)+1, stopst, lev, rec));
	case OPLUS_:
		/* dialectsh: lastpos is put back when a path fails (it was left as the failed path set it, so an empty
		 * pass was not seen as one, and (.*)(aab|a?.?)+\1 recursed without end) */
		assert(m->lastpos != NULL);
		assert(lev+1 <= m->g->nplus);
		/* dialectsh: and lastpos[nplus+1+lev] is NULL in the first pass: a later pass that matches null is no pass
		 * (POSIX; it reported an empty last iteration, as dissect did) */
		ssp = m->lastpos[lev+1];
		dp = m->lastpos[m->g->nplus+1+lev+1];
		m->lastpos[lev+1] = sp;
		m->lastpos[m->g->nplus+1+lev+1] = NULL;
		{
			const char *odp = dp;

			dp = backref(m, sp, stop, ss+1, stopst, lev+1, rec);
			if (dp == NULL) {
				m->lastpos[lev+1] = ssp;
				m->lastpos[m->g->nplus+1+lev+1] = odp;
			}
		}
		return(dp);
	case O_PLUS:
		if (sp == m->lastpos[lev]) {	/* last pass matched null */
			if (m->lastpos[m->g->nplus+1+lev] != NULL)
				return(NULL);	/* dialectsh: not after a pass */
			return(backref(m, sp, stop, ss+1, stopst, lev-1, rec));
		}
		/* try another pass */
		ssp = m->lastpos[lev];
		dp = m->lastpos[m->g->nplus+1+lev];
		m->lastpos[lev] = sp;
		m->lastpos[m->g->nplus+1+lev] = sp;
		{
			const char *odp = dp;

			dp = backref(m, sp, stop, ss-OPND(s)+1, stopst, lev, rec);
			m->lastpos[lev] = ssp;
			m->lastpos[m->g->nplus+1+lev] = odp;
		}
		if (dp == NULL)
			return(backref(m, sp, stop, ss+1, stopst, lev-1, rec));
		else
			return(dp);
	case OCH_:		/* find the right one, if any */
		ssub = ss + 1;
		esub = ss + OPND(s) - 1;
		assert(OP(m->g->strip[esub]) == OOR1);
		for (;;) {	/* find first matching branch */
			/*
			 * dialectsh: the branch and then the rest (to stopst: the branch's OOR1 skips to after the O_CH);
			 * to esub the branch had to end the string, so (a|b)\1 never matched
			 */
			dp = backref(m, sp, stop, ssub, stopst, lev, rec);
			if (dp != NULL)
				return(dp);
			/* that one missed, try next one */
			if (OP(m->g->strip[esub]) == (sop)O_CH)
				return(NULL);	/* there is none */
			esub++;
			assert(OP(m->g->strip[esub]) == (sop)OOR2);
			ssub = esub + 1;
			esub += OPND(m->g->strip[esub]);
			if (OP(m->g->strip[esub]) == (sop)OOR2)
				esub--;
			else
				assert(OP(m->g->strip[esub]) == O_CH);
		}
		/* NOTREACHED */
		break;
	case OLPAREN:		/* must undo assignment if rest fails */
		i = OPND(s);
		assert(0 < i && i <= m->g->nsub);
		offsave = m->pmatch[i].rm_so;
		m->pmatch[i].rm_so = sp - m->offp;
		dp = backref(m, sp, stop, ss+1, stopst, lev, rec);
		if (dp != NULL)
			return(dp);
		m->pmatch[i].rm_so = offsave;
		return(NULL);
	case ORPAREN:		/* must undo assignment if rest fails */
		i = OPND(s);
		assert(0 < i && i <= m->g->nsub);
		offsave = m->pmatch[i].rm_eo;
		m->pmatch[i].rm_eo = sp - m->offp;
		dp = backref(m, sp, stop, ss+1, stopst, lev, rec);
		if (dp != NULL)
			return(dp);
		m->pmatch[i].rm_eo = offsave;
		return(NULL);
	default:		/* uh oh */
		assert(nope);
		break;
	}

	/* "can't happen" */
	assert(nope);
	/* NOTREACHED */
	return "shut up gcc";
}

/*
 - walk - step through the string either quickly or slowly
 == static const char *walk(struct match *m, const char *start, \
 ==	const char *stop, sopno startst, sopno stopst, bool fast);
 */
static const char * /* where it ended, or NULL */
walk(struct match *m, const char *start, const char *stop, sopno startst,
	sopno stopst, bool fast)
{
	states st = m->st;
	states fresh = m->fresh;
	states empty = m->empty;
	states tmp = m->tmp;
	const char *p = start;
	wint_t c;
	wint_t lastc;		/* previous c */
	wint_t flagch, wflag;
	int i, sflags;
	const char *matchp;	/* last p at which a match ended */
	size_t clen;
	const struct match *bm;

	sflags = 0;
	AT("slow", start, stop, startst, stopst);
	CLEAR(st);
	/* dialectsh: dcheck() starts in its states, and an O_PLUS where it starts may be held (dissect_gnu) */
	bm = m->ninits > 0 && m->itst != NULL ? m : NULL;
	if (m->ninits > 0)
		for (i = 0; i < m->ninits; i++)
			SET1(st, m->inits[i]);
	else
		SET1(st, startst);
	SP("sstart", st, *p);
	st = step(m->g, startst, stopst, st, NOTHING, st, sflags, bm);
	if (fast)
		ASSIGN(fresh, st);
	matchp = NULL;
#ifdef RXCACHE
	unsigned rxmode = (MB_CUR_MAX > 1 ? 0x100u : 0) | (fast ? 0x200u : 0) | 0x80000000u;
	unsigned long rxrange = (unsigned long)startst << 32 | (unsigned long)stopst;
#endif
	if (start == m->beginp)
		c = OUT;
	else
		c = rx_prevc(m->beginp, start);	/* dialectsh: the whole character */
	for (;;) {
		/* next character */
		lastc = c;
		sflags = 0;
		if (p == m->endp) {
			c = OUT;
			clen = 0;
		} else
			clen = XMBRTOWC(&c, p, m->endp - p, &m->mbs, BADCHAR);

		if (fast && EQ(st, fresh))
			matchp = p;

		/* is there an EOL and/or BOL between lastc and c? */
		flagch = '\0';
		i = 0;
		if ( (lastc == '\n' && m->g->cflags&REG_NEWLINE) ||
				(lastc == OUT && !(m->eflags&REG_NOTBOL)) ) {
			flagch = BOL;
			i = m->g->nbol;
		}
		if ( (c == '\n' && m->g->cflags&REG_NEWLINE) ||
				(c == OUT && !(m->eflags&REG_NOTEOL)) ) {
			flagch = (flagch == BOL) ? BOLEOL : EOL;
			i += m->g->neol;
		}
		if (lastc == OUT && (m->eflags & REG_NOTBOL) == 0) {
			sflags |= SBOS;
			/* Step one more for BOS. */
			i++;
		}
		if (c == OUT && (m->eflags & REG_NOTEOL) == 0) {
			sflags |= SEOS;
			/* Step one more for EOS. */
			i++;
		}
		/*
		 * dialectsh: the line's ends and the word boundaries are stepped together until nothing changes, so \>$, \<^ and
		 * \b\b match (each took one turn, the line's ends first); tmp is free here
		 */
		wflag = '\0';
		if (m->g->iflags & USEWORD) {
			if (!ISWORD(lastc) && ISWORD(c))
				wflag = BOW;
			else if (ISWORD(lastc) && !ISWORD(c))
				wflag = EOW;
			else
				wflag = NWBND;
		}
		if (i != 0 || wflag != '\0')
			do {
				ASSIGN(tmp, st);
				for (int k = i; k > 0; k--)
					st = step(m->g, startst, stopst, st, flagch, st,
					    sflags, p == start ? bm : NULL);
				if (wflag != '\0')
					st = step(m->g, startst, stopst, st, wflag, st, sflags, p == start ? bm : NULL);
			} while (!EQ(st, tmp));
		SP("sboleol", st, c);

		/* are we done? */
		if (ISSET(st, stopst)) {
			if (fast)
				break;
			else {
				matchp = p;
				if (m->ends != NULL)	/* dialectsh: dlongest() */
					m->ends[p - m->endsbase] = 1;
			}
		}
		if (EQ(st, empty) || p == stop || clen > (size_t)(stop - p))
			break;		/* NOTE BREAK OUT */

		/* no, we must deal with this character */
		ASSIGN(tmp, st);
		if (fast)
			ASSIGN(st, fresh);
		else
			ASSIGN(st, empty);
		assert(c != OUT);
#ifdef RXCACHE
		/* dialectsh: a character's step from a set of states is looked up once (a lazily built DFA) */
		if (m->cache != NULL && c < 256) {
			unsigned key = rxmode | (unsigned)c;
			struct rxcent *e = &m->cache[RXC_HASH(tmp, key, rxrange)];

			if (e->key == key && e->bef == (unsigned long)tmp && e->range == rxrange)
				st = e->aft;
			else {
				st = step(m->g, startst, stopst, tmp, c, st, sflags, NULL);
				e->bef = tmp;
				e->aft = st;
				e->key = key;
				e->range = rxrange;
			}
		} else
#endif
		st = step(m->g, startst, stopst, tmp, c, st, sflags, NULL);
		SP("saft", st, c);
		assert(EQ(step(m->g, startst, stopst, st, NOTHING, st, sflags, NULL),
		    st));
		p += clen;
	}

	m->walked += ((size_t)(p - start) + 1) * (size_t)(stopst - startst + 1);
	m->wdead = EQ(st, empty);
	ASSIGN(m->wlast, st);
	if (fast) {
		assert(matchp != NULL);
		m->coldp = matchp;
		if (ISSET(st, stopst))
			return (p + XMBRTOWC(NULL, p, stop - p, &m->mbs, 0));
		else
			return (NULL);
	} else
		return (matchp);
}

/*
 - step - map set of states reachable before char to set reachable after
 == static states step(struct re_guts *g, sopno start, sopno stop, \
 ==	states bef, int ch, states aft);
 == #define	BOL	(OUT-1)
 == #define	EOL	(BOL-1)
 == #define	BOLEOL	(BOL-2)
 == #define	NOTHING	(BOL-3)
 == #define	BOW	(BOL-4)
 == #define	EOW	(BOL-5)
 == #define	BADCHAR	(BOL-6)
 == #define	NONCHAR(c)	((c) <= OUT)
 */
static states
step(struct re_guts *g,
	sopno start,		/* start state within strip */
	sopno stop,		/* state after stop state within strip */
	states bef,		/* states reachable before */
	wint_t ch,		/* character or NONCHAR code */
	states aft,		/* states already known reachable after */
	int sflags,		/* state flags */
	const struct match *bm)	/* dialectsh: dissect_gnu()'s held O_PLUSes, or NULL */
{
	cset *cs;
	sop s;
	sopno pc;
	onestate here;		/* note, macros know this name */
	sopno look;
	int i;

	for (pc = start, INIT(here, pc); pc != stop; pc++, INC(here)) {
		s = g->strip[pc];
		switch (OP(s)) {
		case OEND:
			assert(pc == stop-1);
			break;
		case OCHAR:
			/* only characters can match */
			assert(!NONCHAR(ch) || ch != OPND(s));
			if (ch == OPND(s))
				FWD(aft, bef, 1);
			break;
		case OBOS:
			if ((ch == BOL || ch == BOLEOL) && (sflags & SBOS) != 0)
				FWD(aft, bef, 1);
			break;
		case OEOS:
			if ((ch == EOL || ch == BOLEOL) && (sflags & SEOS) != 0)
				FWD(aft, bef, 1);
			break;
		case OBOL:
			if (ch == BOL || ch == BOLEOL)
				FWD(aft, bef, 1);
			break;
		case OEOL:
			if (ch == EOL || ch == BOLEOL)
				FWD(aft, bef, 1);
			break;
		case OBOW:
			if (ch == BOW)
				FWD(aft, bef, 1);
			break;
		case OEOW:
			if (ch == EOW)
				FWD(aft, bef, 1);
			break;
		case OWBND:
			if (ch == BOW || ch == EOW)
				FWD(aft, bef, 1);
			break;
		case ONWBND:
			if (ch == NWBND)
				FWD(aft, aft, 1);
			break;
		case OANY:	/* dialectsh: not a byte that is no character; NUL is one, as in GNU sed and grep -a, unless REG_NONUL */
			if (!NONCHAR(ch) && !RX_BAD(ch) && (ch != 0 || !(g->cflags&REG_NONUL)))
				FWD(aft, bef, 1);
			break;
		case OANYOF:
			cs = &g->sets[OPND(s)];
			if (!NONCHAR(ch) && RX_CHIN(cs, ch))
				FWD(aft, bef, 1);
			break;
		case OBACK_:		/* ignored here */
		case O_BACK:
			FWD(aft, aft, 1);
			break;
		case OPLUS_:		/* forward, this is just an empty */
			FWD(aft, aft, 1);
			break;
		case O_PLUS:		/* both forward and back */
			/*
			 * dialectsh: a pass of dissect_gnu()'s that began here and matched nothing ends its loop (but is not
			 * taken at all in the case dchoose() sets strict for)
			 */
			if (bm != NULL && bm->itst[pc] == bm->itsp) {
				if (!bm->itmust[pc] || !bm->strict)
					FWD(aft, aft, 1);
				break;
			}
			FWD(aft, aft, 1);
			i = ISSETBACK(aft, OPND(s));
			BACK(aft, aft, OPND(s));
			if (!i && ISSETBACK(aft, OPND(s))) {
				/* oho, must reconsider loop body */
				pc -= OPND(s) + 1;
				INIT(here, pc);
			}
			break;
		case OQUEST_:		/* two branches, both forward */
			FWD(aft, aft, 1);
			FWD(aft, aft, OPND(s));
			break;
		case O_QUEST:		/* just an empty */
			FWD(aft, aft, 1);
			break;
		case OLPAREN:		/* not significant here */
		case ORPAREN:
			FWD(aft, aft, 1);
			break;
		case OCH_:		/* mark the first two branches */
			FWD(aft, aft, 1);
			assert(OP(g->strip[pc+OPND(s)]) == (sop)OOR2);
			FWD(aft, aft, OPND(s));
			break;
		case OOR1:		/* done a branch, find the O_CH */
			if (ISSTATEIN(aft, here)) {
				for (look = 1;
				    OP(s = g->strip[pc+look]) != (sop)O_CH;
				    look += OPND(s))
					assert(OP(s) == (sop)OOR2);
				FWD(aft, aft, look + 1);
			}
			break;
		case OOR2:		/* propagate OCH_'s marking */
			FWD(aft, aft, 1);
			if (OP(g->strip[pc+OPND(s)]) != (sop)O_CH) {
				assert(OP(g->strip[pc+OPND(s)]) == (sop)OOR2);
				FWD(aft, aft, OPND(s));
			}
			break;
		case O_CH:		/* just empty */
			FWD(aft, aft, 1);
			break;
		default:		/* ooooops... */
			assert(nope);
			break;
		}
	}

	return(aft);
}

#ifdef REDEBUG
/*
 - print - print a set of states
 == #ifdef REDEBUG
 == static void print(struct match *m, const char *caption, states st, \
 ==	int ch, FILE *d);
 == #endif
 */
static void
print(struct match *m,
	const char *caption,
	states st,
	int ch,
	FILE *d)
{
	struct re_guts *g = m->g;
	sopno i;
	int first = 1;

	if (!(m->eflags&REG_TRACE))
		return;

	fprintf(d, "%s", caption);
	if (ch != '\0')
		fprintf(d, " %s", pchar(ch));
	for (i = 0; i < g->nstates; i++)
		if (ISSET(st, i)) {
			fprintf(d, "%s%lu", (first) ? "\t" : ", ", i);
			first = 0;
		}
	fprintf(d, "\n");
}

/*
 - at - print current situation
 == #ifdef REDEBUG
 == static void at(struct match *m, const char *title, const char *start, \
 ==			 const char *stop, sopno startst, sopno stopst);
 == #endif
 */
static void
at(	struct match *m,
	const char *title,
	const char *start,
	const char *stop,
	sopno startst,
	sopno stopst)
{
	if (!(m->eflags&REG_TRACE))
		return;

	printf("%s %s-", title, pchar(*start));
	printf("%s ", pchar(*stop));
	printf("%ld-%ld\n", (long)startst, (long)stopst);
}

#ifndef PCHARDONE
#define	PCHARDONE	/* never again */
/*
 - pchar - make a character printable
 == #ifdef REDEBUG
 == static const char *pchar(int ch);
 == #endif
 *
 * Is this identical to regchar() over in debug.c?  Well, yes.  But a
 * duplicate here avoids having a debugging-capable regexec.o tied to
 * a matching debug.o, and this is convenient.  It all disappears in
 * the non-debug compilation anyway, so it doesn't matter much.
 */
static const char *		/* -> representation */
pchar(int ch)
{
	static char pbuf[10];

	if (isprint((uch)ch) || ch == ' ')
		sprintf(pbuf, "%c", ch);
	else
		sprintf(pbuf, "\\%o", ch);
	return(pbuf);
}
#endif
#endif

#undef	stepback
#undef	dlongest
#undef	dlongest_in
#undef	dpiece
#undef	dbranches
#undef	dnull
#undef	dgnuhow
#undef	dcheck
#undef	dchoose
#undef	dtake
#undef	dalive
#undef	plong
#undef	pfits
#undef	dprefer
#undef	dissect_gnu
#undef	matcher
#undef	walk
#undef	dissect
#undef	backref
#undef	step
#undef	print
#undef	at
#undef	match
