# SPDX-License-Identifier: MIT
X=$H/examples/scripts
mkdir files && cd files || exit 1
mkdir profiles archive
printf hi > profiles/.profile
printf dev > profiles/.profile-dev
touch profiles/nonhidden profiles/.other
ln -s .profile profiles/.profile-link
t files-config '.profile 2 .profile-dev 3/0' profiles backup < "$X/files-config.dsh"
dotbad=$bad dots='[backup/.profile, backup/.profile-dev]'
# A known fault with musl (CHANGELOG.md, "New known issues" of 0.1.2): its glob() finds no hidden file for a pattern whose
# leading dot is escaped. There, and only there, that output passes too, and is named
t files-dot "$dots $dots 600/0" <<'EOF_DSH' > dot.out
println(glob("backup/\\.profile*"), glob("backup/**/\\.profile*"), File("backup/.profile").mode())
EOF_DSH
if [ "$got" = "[] $dots 600/0" ] && ls /lib/ld-musl-* > /dev/null 2>&1; then
  echo "ok files-dot known musl: glob() does not take an escaped dot for a leading one"
  bad=$dotbad
else cat dot.out; fi
t files-pack '/0' <<'EOF_DSH'
val src = File("backup/.profile-dev")
src.gzipTo("archive/app data.gz")
File("archive/app data.sha256").writeLines([src.sha256()])
EOF_DSH
t files-verify 'ok app data/0' archive < "$X/files-restore.dsh"
echo wrong > 'archive/app data.sha256'
t files-mismatch 'mismatch app data/1' archive < "$X/files-restore.dsh"
# A valid sequence is one character. Each byte of invalid UTF-8 counts separately.
mkdir names
touch names/é "names/$(printf '\340\200\200')" "names/$(printf '\355\240\200')" "names/$(printf '\364\220\200\200')"
t files-width '1 1 2 2 1 1/0' <<'EOF_DSH'
for (p in ["?", "???", "????"]) println(File("names").glob(p).size, glob("names/**/" + p).size)
EOF_DSH
t files-extra-block 'mkdir takes no block false stat takes no block setMode takes no block 600/0' <<'EOF_DSH'
val target = File("unwanted")
try { target.mkdir { false } } catch (e) { println(e.message) }
println(target.exists())
val f = File("backup/.profile")
try { f.stat(follow = false) { println(it) } } catch (e) { println(e.message) }
try { f.setMode("644") { false } } catch (e) { println(e.message) }
println(f.mode())
EOF_DSH
t files-extra-path 'normalize takes no arguments, not 1 resolve takes one argument, not 2/0' <<'EOF_DSH'
val f = File("src")
try { println(f.normalize("a")) } catch (e) { println(e.message) }
try { println(f.resolve("a", "b")) } catch (e) { println(e.message) }
EOF_DSH
cd "$T" || exit 1
mkdir -p build-example/src/lib && cd build-example || exit 1
touch "src/lib/a b.c" src/main.c src/main.h
t files-build 'src/lib/a b.c build/lib/a b.o src/main.c build/main.o/0' < "$X/files-build.dsh"
t files-build-dir 'true/0' <<'E'
println(File("build/lib").isDirectory())
E
cd "$T" || exit 1
