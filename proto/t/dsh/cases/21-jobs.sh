# SPDX-License-Identifier: MIT
t jobs-revenue 'web 525 ops 500/0' web ops < "$H/examples/scripts/jobs-revenue.dsh"
t jobs-empty-filter '/0' < "$H/examples/scripts/jobs-revenue.dsh"
t jobs-comment-filter '1 0/0' <<'E'
val ids = [2, 4]
println(sql { SELECT 2 IN ( /* ids */ ${ids} -- selected
) }.scalar(), sql { SELECT 5 IN ($ids) }.scalar())
E
printf 'ERROR\nWARN\n\nWARN\n' > jobs.log
printf '\n   \n' > 'jobs blank'
printf 'a\nb\n' > jobs-other.log
t jobs-count 'jobs.log 3 jobs blank 0 jobs-other.log 2 total 5/0' jobs.log 'jobs blank' jobs-other.log \
  < "$H/examples/scripts/jobs-count.dsh"
tb jobs-bad-param 's:5: sql: a list cannot be a parameter; a list is a parameter only as the whole of an IN list: x in ($xs)/1' <<'E'
val ids = [2, 3]
sql {
  SELECT 1
  WHERE 1 =
    $ids
}
E
tb jobs-bad-in 's:8: sql: IN ( ): element 0 is a list; the list holds values (text, numbers, Booleans, null)/1' <<'E'
val ids = [[2, 3]]
sql(
  sqlite.memory()
) {
  SELECT ${1 +
    2} AS n
  WHERE 1 IN (
    $ids
  )
}
E
tb jobs-bad-column 's:5: sql: no such column: missing/1' <<'E'
sql(
  sqlite.memory()
) {
  SELECT 1,
    missing
}
E
