# SPDX-License-Identifier: MIT
# examples/scripts: scripts of the kind people write in bash, each run on a little data of its own
X=$H/examples/scripts
mkdir ex && cd ex || exit 1
mkdir photos && touch "photos/Summer Day.JPG" "photos/Žluťoučký kůň.jpeg" photos/ok.jpg photos/notes.txt
t ex-rename-dry "Summer Day.JPG -> summer_day.jpg Žluťoučký kůň.jpeg -> zlutoucky_kun.jpg renamed 0 Summer Day.JPG notes.txt ok.jpg"\
" Žluťoučký kůň.jpeg/0" < "$X/rename-photos.dsh"
t ex-rename-apply "Summer Day.JPG -> summer_day.jpg Žluťoučký kůň.jpeg -> zlutoucky_kun.jpg renamed 2 notes.txt ok.jpg"\
" summer_day.jpg zlutoucky_kun.jpg/0" photos --apply < "$X/rename-photos.dsh"
printf '%s\n' '1.2.3.4 - - [20/Dec/2026:10:00:00 +0000] "GET /a HTTP/1.1" 200 1000' \
  '1.2.3.4 - - [20/Dec/2026:10:00:01 +0000] "GET /b HTTP/1.1" 404 10' \
  '5.6.7.8 - - [20/Dec/2026:10:00:02 +0000] "POST /c HTTP/1.1" 500 0' 'junk' > access.log
t ex-log-summary "parsed 3 lines, 1 unparsable 1.2.3.4           2 req     1010 bytes 5.6.7.8           1 req        0 bytes"\
" [200: 1, 404: 1, 500: 1] ERR 404 GET /b ERR 500 POST /c total MB: 0.001/0" < "$X/log-summary.dsh"
mkdir app && echo hi > app/index.html
cp "$X/deploy.dsh" deploy.dsh
got=$("$D" deploy.dsh 2>/dev/null; echo "/$?") tn=ex-deploy tw="true/0"; check_output
got=$(sleep 1; "$D" deploy.dsh --fail 2>&1 | sed 's/\[[0-9:]*\]/[T]/; s/[0-9]\{14\}/STAMP/g') tn=ex-deploy-fail
tw="[T] building releases/STAMP health check failed [T] deploy failed: sh: exit status 3 (status 3) [T] still on STAMP"\
" [T] done"; check_output
t ex-backup "true 2 gzip 3 [*.o] [a, b] dest very verbose/0" -nvv -k 3 -x '*.o' a b dest < "$X/backup-options.dsh"
t ex-backup-usage "backup: missing SRC... Usage: backup [options] SRC... DEST Try 'backup --help' for more./2"\
  < "$X/backup-options.dsh"
t ex-strings "[name: My App, port: 8080, debug: yes, empty: ] [hello-world, unicode-test, spaces] the quick brown fox"\
" jumps over the lazy dog again and again name            |     size a.txt           |       12 longer-name.bin |"\
"   123456 cba c-b-a e el x=s y=003.1 z=ff -1 1 日本/0" < "$X/strings.dsh"
t ex-env-file "[DB_HOST: localhost, DB_PORT: 5432, GREETING: hello world] localhost:5432 hello world 1,234,567 0003.142"\
" 1.234568e+04          r|l         | 12.35%/0" < "$X/env-file.dsh"
t ex-retry "attempt 1 failed: sh: exit status 7; retrying in 0.05s attempt 2 failed: sh: exit status 7; retrying in 0.1s"\
" ok after 3 attempt 1 failed: false: exit status 1; retrying in 0.05s gave up: 1 timeout: sleep: timed out after 0.2 s/0"\
  < "$X/retry.dsh"
t ex-parallel "a: up-a b: up-b c: DOWN d: up-d failed: c/1" < "$X/parallel-checks.dsh"
cd "$T" || exit 1
