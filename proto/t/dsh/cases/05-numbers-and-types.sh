# SPDX-License-Identifier: MIT

# integer overflow is an error
OV="integer overflow: the result of"
OVT="does not fit in 64 bits (-9223372036854775808 to 9223372036854775807); for an approximate value convert first: x.toDouble()"
t ov-add "s:2: $OV '+' $OVT/1" <<'E'
val a = 9223372036854775807
println(a + 1)
E
t ov-literals "s:1: $OV '+' $OVT/1" <<'E'
println(9223372036854775807 + 1)
E
t ov-sub "s:2: $OV '-' $OVT/1" <<'E'
val m = -9223372036854775807 - 1
println(m - 1)
E
t ov-neg "s:2: $OV '-' $OVT/1" <<'E'
val m = -9223372036854775807 - 1
println(-m)
E
t ov-div "s:2: $OV '/' $OVT/1" <<'E'
val m = -9223372036854775807 - 1
println(m / -1)
E
t ov-mul "2432902008176640000 s:1: $OV '*' $OVT/1" <<'E'
fun fact(n) = if (n < 2) 1 else n * fact(n - 1)
println(fact(20))
println(fact(21))
E
t ov-inc "s:2: $OV '+' $OVT/1" <<'E'
val l = [9223372036854775807]
l[0]++
E
t ov-sum "s:1: integer overflow: the exact sum does not fit (dialectsh keeps an integer in 64 bits, a numerator and a"\
" denominator of 64 bits each); for an approximate value convert the terms first: map { it.toDouble() }/1" <<'E'
println([9223372036854775807, 1].sum())
E
# a Double against an exact
# number compares exact values (==, keys, distinct, sorting agree); exact text reads back; NaN sorts last and min/max
# give it; %e/%g of an exact number are half up on its value; -0.0 survives text and JSON; the least Int is a literal;
# a Double key against a text key is the twin error for [] and in alike; '%' refuses a fraction beside a Double; a
# Double's text is the shortest that reads back; a whole Double is an index everywhere; precision past 100 is refused
t numbers-exact-compare "true false false null 2 2 [9007199254740992.0, 9007199254740992, 9007199254740993,"\
" 9007199254740995] false true true true true 0.000000000931322574615478515625 true true 1 10 0 10 0 '1e-1000000' is not a"\
" number that fits exactly in 64 bits; for an approximate value s.toDouble() [1, 2, 3, NaN] NaN NaN NaN NaN NaN [NaN, 3, 1]"\
" 1.3 1.3e+00 1.3 9007199254740993 3.333333e-01 1E-10 3.e+01 100000 1e+06 format: the precision 101 is more than 100 places"\
" 102 -Infinity -Infinity -Infinity -Infinity -4611686018427387904 true -4611686018427387903 the map has the key \"1\""\
" (text), not 1 (a number); look it up as k.toString() the map has the key \"1\" (text), not 1 (a number); look it up as"\
" k.toString() '%' takes integers (it is Kotlin's rem), not 1.5; '/' is exact in dialectsh script: if that came from a"\
" division, write a.floorDiv(b) there; for the floored remainder of a fraction, a.mod(b) '%' takes integers (it is Kotlin's"\
" rem), not 0.5; '/' is exact in dialectsh script: if that came from a division, write a.floorDiv(b) there; for the floored"\
" remainder of a fraction, a.mod(b) 1.0 5.960464477539063e-08 true 5.960464477539063e-08 0.00000005960464477539 17 17 null"\
" [1, 2] -4611686018427387904 -4,611,686,018,427,387,904 the range 0..67108864 has 67108865 elements, too many to make a"\
" list; loop over it with for/0" <<'E'
fun probe(f) = try { f() } catch (e) { e.message }
val a = 9007199254740992
val b = a + 1
val d = b.toDouble()
println(a == d, b == d, a == b, [(b): "invoice"][d], [b, d, a].distinct().size, [d, b, a].distinct().size, [b, d, a, b + 2].sorted())
println(0.1.toDouble() == 0.1, 0.5.toDouble() == 1 / 2, (1 / 3).toDouble() < 1 / 3, 1e300.toDouble() > 4611686018427387903, -0.0.toDouble() == 0)
val x = 1 / 1073741824
println(x, x.toString().toRational() === x, 0.000000000931322574615478515625 === x, "10000000000000000000/10000000000000000000".toRational())
println("1e+000001".toRational(), "0e1000000".toRational(), 1e+000001, 0e1000000, probe { "1e-1000000".toRational() })
val n = 0.toDouble() / 0
println([2, n, 1, 3].sorted(), min(1, n), min(n, 1), max(n, 1), [2, n, 1].min(), [2, n, 1].max(), [3, n, 1].sortedDescending())
println("%.1f %.1e %.2g %.16g %e %G %#.0e %g %g".format(1.25, 1.25, 1.25, 9007199254740993, 1 / 3, 1 / 10000000000, 25, 100000, 1000000))
println(probe { "%.101f".format(1 / 3) }, "%.100f".format(1 / 3).length)
val z = -0.toDouble()
println(1 / z.toString().toDouble(), 1 / z.toJson().parseJson(), 1 / "-0".toDouble(), 1 / "[-0.0]".parseJson()[0])
println(-4611686018427387904, -4611686018427387904 is Int, -4611686018427387904 + 1)
val m = ["1": 5]
val k = 1.toDouble()
println(probe { m[k] }, probe { k in m })
println(probe { 1.5 % 1.toDouble() }, probe { 1.toDouble() % (1 / 2) }, 7.toDouble() % 2)
val t = pow(2, -24).toDouble()
println(t, "5.960464477539063e-08".toDouble() == t, t.toJson(), "%.20f".format(t))
println([17][0.toDouble()], [17].getOrNull(0.toDouble()), [17].getOrNull(1.toDouble()), [1, 2, 3].subList(0.toDouble(), 2.toDouble()))
val y = "-4611686018427387904".toInt().toDouble()
println("%d".format(y), "%,d".format(y))
println(probe { (0..67108864).toList() })
E
# sum, sumOf and average add in wide numbers: only the result must fit
t sum-wide "3000000000000000000 3000000000000000000 9223372036854775807 0.5 3000000000000000000 1.3333333333333333 s:6:"\
" number overflow: the exact average does not fit (dialectsh keeps an integer in 64 bits, a numerator and a denominator of"\
" 64 bits each); for an approximate value convert the terms first: map { it.toDouble() }/1" <<'E'
val n = 3000000000000000000
println([n, n].average(), [n, n, -n].sum(), [9223372036854775807, 9223372036854775807, -9223372036854775807].sum())
println([1 / 9223372036854775807, 1 / 2, -1 / 9223372036854775807].sum())
println([n, n, -n].sumOf { it })
println([1, 1.toDouble(), 2].average())
println([1 / 9223372036854775807, 1 / 9223372036854775806].average())
E
t ov-toint "s:1: toInt: 1e+30 does not fit in dialectsh's integers (64 bits, -9223372036854775808 to 9223372036854775807);"\
" keep it as text, or x.toDouble()/1" <<'E'
println(1.0e30.toDouble().toInt())
E
t ov-literal "s:1:9: the integer 9223372036854775808 does not fit in dialectsh's integers (64 bits, the largest is"\
" 9223372036854775807); for an approximate value write a Double: 9223372036854775808.0.toDouble() [D2]/2" <<'E'
println(9223372036854775808)
E
t ov-literal-exact "s:1:9: the number 1e300 has no exact value that fits in 64 bits; for an approximate value write 1e300.toDouble() [D2]/2" <<'E'
println(1e300)
E
t ov-edges "4611686018427387903 -4611686018427387903 -9223372036854775808 9223372036854775807 -4611686018427387904 -7/3 0 5"\
" 1e+20 1/1537228672809129301 -9223372036854775808 4611686018427387904 -9223372036854775808 -4611686018427387904/3 number"\
" overflow: the exact result of 1/1537228672809129301 * 1/7 is too large to keep exactly (dialectsh keeps a numerator and a"\
" denominator of 64 bits each); convert one operand first: x.toDouble() (approximate), or round: x.decimal(n)/0" <<'E'
println(2147483647 * 2147483649, -2147483647 * 2147483649, -9223372036854775807 - 1, 0x7fffffffffffffff,
    (-9223372036854775807 - 1) / 2, (7 / -3).toString(), 3 + -3, 2.5 * 2, 1.0e20.toDouble() + -1)
val tiny = 3 / 4611686018427387903
println(tiny.toString(), -9223372036854775808, 4611686018427387903 + 1, -(4611686018427387903 + 1) * 2, ((-9223372036854775807 - 1) / 6).toString())
try { println(tiny * (1 / 7)) } catch (e) { println(e.message) }
E
# the Int edges (-2^63, 2^62, 2^63 - 1) through SQL, JSON, map keys, distinct, sorting, command words and ranges; a
# wide Rational is one value as a key
t int64-edges "true true 4611686018427387904 9223372036854775807 9223372036854775807 [-9223372036854775808,"\
" 4611686018427387904, 9223372036854775807] true w t m 2 [-9223372036854775808, -0.5, 1/3,"\
" 9223372036854775807/9223372036854775806, 4611686018427387904, 9223372036854775807] [9223372036854775807, 1/3, -0.5,"\
" -9223372036854775808] 2 x-9223372036854775808 4611686018427387904 [-9223372036854775808, -9223372036854775807,"\
" -9223372036854775806] [9223372036854775805, 9223372036854775806, 9223372036854775807] a b 2 true false/0" <<'E'
val m = -9223372036854775807 - 1
val r = sql { select ${m} as a, 4611686018427387904 as b, 9223372036854775807 as c, ${9223372036854775807} as d }[0]
println(r.a == m, r.a is Int, r.b, r.c, r.d)
println([m, 4611686018427387904, 9223372036854775807].toJson().parseJson(), "[-9223372036854775808]".parseJson()[0] == m)
val w = 9223372036854775807 / 9223372036854775806
val k = [(w): "w", (1 / 3): "t", (m): "m"]
println(k[9223372036854775807 / 9223372036854775806], k[2 / 6], k[m], [w, 1 / 3, 2 / 6, w].distinct().size)
println([1 / 3, m, 9223372036854775807, -1 / 2, 4611686018427387904, w].sorted().map { it.toString() })
println([1 / 3, m, 9223372036854775807, -1 / 2].sortedDescending().map { it.toString() },
    [9.2233720368547758e18.toDouble(), 9223372036854775807].distinct().size)
println(run { echo x${m} ${4611686018427387904} }.text(), (m..m + 2).toList(), (9223372036854775805..9223372036854775807).toList())
val dk = [(4611686018427387904.toDouble()): "a", (m.toDouble()): "b"]
println(dk[4611686018427387904], dk[m], [m.toDouble(), m, 4611686018427387904, 4611686018427387904.toDouble()].distinct().size, m.toDouble() == m, 9223372036854775807.toDouble() == 9223372036854775807)
E
# literals summed at compile time: the bound is exact, so a chain of small ones cannot creep past 2^63 - 1
t int64-literal-chain "s:1: integer overflow: the result of '+' does not fit in 64 bits (-9223372036854775808 to"\
" 9223372036854775807); for an approximate value convert first: x.toDouble()/1" <<'E'
println(9223372036854767616 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512 + 512)
E
# ranges at the Int bounds: a lazy one stops at its last (x + step would wrap), a progression stepped again keeps its last
t int64-range-ends "[9223372036854775807] [-9223372036854775807, -9223372036854775808] [] 0 9223372036854775806 -2 -2 [10, 9, 8, 7, 6, 5, 4, 3, 2]/0" <<'E'
val x = 9223372036854775807
val m = -9223372036854775808
println((x..x).asSequence().take(3).toList(), (-9223372036854775807 downTo m).asSequence().take(5).toList(), (1 until m).asSequence().toList())
println(((1 until m step 2) step 1).size, ((m..x step 2) step 1).last, (m..0 step 3).last, ((m..0 step 3) step 2).last, ((10 downTo 1 step 4) step 1).toList())
E
# pow with the exponent -2^63: its magnitude read unsigned, so a power that does not fit is an overflow, not 1
t int64-pow-min "pow(2, -9223372036854775808) is too large to keep exactly; for an approximate value: pow(2.toDouble(),"\
" -9223372036854775808) pow(0.5, -9223372036854775808) is too large to keep exactly; for an approximate value:"\
" pow(x.toDouble(), -9223372036854775808) 1 1 -1 -9223372036854775808/0" <<'E'
val m = -9223372036854775808
for (f in [{ pow(2, m) }, { pow(0.5, m) }]) { try { println(f()) } catch (e) { println(e.message) } }
println(pow(1, m), pow(-1, m), pow(-1, m + 1), pow(-2, 63))
E
# a negative Double to an odd Int power past 2^53 keeps its sign (the exponent's Double is even)
t pow-double-parity "-1.0 1.0 -8.0 -0.5/0" <<'E'
val m = -9223372036854775808
println(pow(-1.toDouble(), m + 1), pow(-1.toDouble(), m), pow(-2.toDouble(), 3), pow(-2.toDouble(), -1))
E
# abs of the Double -2^63 is the Double 2^63 (only the Int -2^63 has no abs)
t int64-abs-double "9.223372036854776e+18 integer overflow: the result of 'abs' does not fit in 64 bits"\
" (-9223372036854775808 to 9223372036854775807); for an approximate value convert first: x.toDouble()/0" <<'E'
val m = -9223372036854775808
println(abs(m.toDouble()))
try { println(abs(m)) } catch (e) { println(e.message) }
E
# -2^63 rounded and formatted: no fraction form is needed, so no overflow
t int64-min-format "-9223372036854775808 -9223372036854775808 -9223372036854775808.00 -9.223372e+18 -9.22337e+18 -9.223E+18/0" <<'E'
val m = -9223372036854775808
println(m.decimal(2), m.decimal(0, "floor"), "%.2f".format(m), "%e".format(m), "%g".format(m), "%.3E".format(m))
E
# a sum or average past 64 bits on the way whose exact result is -2^63: the Int, not an overflow
t int64-min-sum "-9223372036854775808 -9223372036854775808 -9223372036854775808 -9223372036854775808 integer overflow: the"\
" exact sum does not fit (dialectsh keeps an integer in 64 bits, a numerator and a denominator of 64 bits each); for an"\
" approximate value convert the terms first: map { it.toDouble() }/0" <<'E'
val m = -9223372036854775808
println([m, m].average(), [m, -1, 1].sum(), [-9223372036854775807, -1 / 2, -1 / 2].sum(), [m, -1, 1].asSequence().sum())
try { println([m, -1].sum()) } catch (e) { println(e.message) }
E
# "%,d" takes a whole Double in the Int range, as "%d" does
t int64-grouped-double "4,611,686,018,427,387,904 -9,223,372,036,854,775,808/0" <<'E'
println("%,d".format(4611686018427387904.toDouble()), "%,d".format((-9223372036854775808).toDouble()))
E
# -2^63 written as a decimal or a whole fraction reads as the Int, as -2^63 written plainly does
t int64-min-text "-9223372036854775808 true -9223372036854775808 true true '9223372036854775808.0' is not a number that fits"\
" exactly in 64 bits; for an approximate value s.toDouble()/0" <<'E'
val a = "-9223372036854775808.0".toRational()
val b = "-18446744073709551616/2".toRational()
println(a, a is Int, b, b is Int, "-9223372036854775808.0".parseJson() is Int)
try { println("9223372036854775808.0".toRational()) } catch (e) { println(e.message) }
E
# the literal -2^63 with a point or an exponent is the Int, as its text is; without the minus it does not fit
t int64-min-literal-dec "-9223372036854775808 true -9223372036854775808 -9223372036854775808/0" <<'E'
val x: Int = -9223372036854775808.0
println(x, -9223372036854775808e0 is Int, -922337203685477580.8e1, x + 0)
E
t int64-min-literal-dec-pos "s:1:11: the number 9223372036854775808.0 has no exact value that fits in 64 bits; for an"\
" approximate value write 9223372036854775808.0.toDouble() [D2]/2" <<'E'
println(-(9223372036854775808.0))
E
# removeIf / removeAll / retainAll whose predicate throws: the list is as it was (every decision is made before a change)
t removeif-throws "[1, 2, 3] 3 [1, 2, 3, 4] [5, 6, 7] true [1, 3] 134 [1, 2, 4, 5, 7] 200 [64, 65, 128, 129]/0" <<'E'
val xs = [1, 2, 3]
try { xs.removeIf { if (it == 3) throw "stop"
  it == 1 } } catch (e) { println(xs, xs.size) }
val ys = [1, 2, 3, 4]
try { ys.retainAll { if (it == 4) throw "stop"
  it % 2 == 1 } } catch (e) { println(ys) }
val ws = [5, 6, 7]
try { ws.removeAll { if (it == 7) throw "stop"
  it == 5 } } catch (e) { println(ws) }
println(ys.removeIf { it % 2 == 0 }, ys)
val zs = (1..200).toList()
zs.removeIf { it % 3 == 0 }
val vs = (1..130).toList()
vs.retainAll { it == 64 || it == 65 || it == 128 || it == 129 }
println(zs.size, zs.take(5), zs.last(), vs)
E
# counts up to 2^63 - 1 on lists: drop does not wrap its start (it hung), a window past the end is partial, not empty
t int64-list-counts "[] [] [[1, 2, 3], [2, 3], [3]] [] [[1, 2]] [1, 2]/0" <<'E'
val x = 9223372036854775807
println([1, 2].drop(x), [1, 2].asSequence().drop(x).toList(), [1, 2, 3].windowed(x, 1, true), [1, 2, 3].windowed(x), [1, 2, 3].windowed(2, x, true), [1, 2].takeLast(x))
E
# a lazy chunked whose source ends inside the last chunk does not pull it again (a zip read on past its end)
t seq-chunked-end "pulled 1 pulled 2 pulled 3 [[[1, 10], [2, 20]]] [[1, 2], [3, 4], [5]]/0" <<'E'
val s = [1, 2, 3, 4, 5].asSequence().onEach { println("pulled " + it) }.zip([10, 20].asSequence())
println(s.chunked(3).toList(), [1, 2, 3, 4, 5].asSequence().chunked(2).toList())
E
# a stepped byte slice ends at the last index its range reaches, as a list's slice does (0..10 step 3 is 0, 3, 6, 9)
t bytes-slice-step "[97, 100, 103, 106] [97, 100, 103, 106] [106, 102, 98] [98] slice 0..12 step 4 is out of range (size 10)/0" <<'E'
val b = "abcdefghij".toBytes()
println(b.slice(0..10 step 3).toList(), [97, 98, 99, 100, 101, 102, 103, 104, 105, 106].slice(0..10 step 3), b.slice(9 downTo 0 step 4).toList(), b.slice(1..20 step 30).toList())
try { println(b.slice(0..12 step 4)) } catch (e) { println(e.message) }
E

# float text: the shortest that reads back
t float-text "0.3333333333333333 0.30000000000000004 0.1 0.6666666666666666 5.0 1e+20 1e-07 123456789.125 -0.0 Infinity NaN/0" <<'E'
val one = 1.toDouble()
println(one / 3, 0.1.toDouble() + 0.2.toDouble(), 0.1.toDouble(), 2 / 3.toDouble(), 5.toDouble(), 1.0e20.toDouble(), 1.0e-7.toDouble(), 123456789.125.toDouble(), -0.0.toDouble(), 1.0e308.toDouble() * 10, 0.0.toDouble() / 0)
E
t exact-text "0.3 1/3 0.5 -7/6 0.125 2 1/3 7/2/0" <<'E'
println(0.1 + 0.2, (1 / 3).toString(), 1 / 2, (-7 / 6).toString(), 1 / 8, 3 * (2 / 3), (1 / 3).toString(), "${7 / 2}".replace(".5", "/2").replace("3/2", "7/2"))
E
t float-arg "0.3333333333333333|0.1|0.25 s:4: 1/3 has a fraction part, so it is not a command argument (an exact number, as"\
" '/' gives, is not turned into a decimal quietly): for a decimal write x.toDouble() (sleep \${d.toDouble()}) or"\
" \"%.2f\".format(x); for an integer a.floorDiv(b) or x.roundToInt()/1" <<'E'
val x = 1.toDouble() / 3
val y = 0.1
println(run { echo $x } + "|" + "${y}" + "|" + run { echo ${(1 / 4).toDouble()} })
run { echo ${1 / 3} }
E
t float-json "[0.1,0.3333333333333333,5.0,5,0.25] true false true s:4: toJson: 1/3 has no decimal form; round it: x.decimal(n), or x.toDouble()/1" <<'E'
val j = [0.1, 1.toDouble() / 3, 5.toDouble(), 5, 1 / 4].toJson()
val b = j.parseJson()
println(j, b[2] == 5, b[1] == 1.toDouble() / 3, b[4] is Rational)
println([1 / 3].toJson())
E

# member access
t member-props "2 [a, b] [1, 2] 1 null 5/0" <<'E'
val m = [a: 1, b: 2]
val n = [size: 5]
println(m.size, m.keys, m.values, m.a, m.nope, n["size"])
E
t member-both "s:2: 'size' is both a key of this map and its count: write m[\"size\"] for the key, m.entries.size for the count/1" <<'E'
val m = [size: 9]
println(m.size)
E
t member-method-as-prop "s:2: 'isEmpty' is a method of maps: write m.isEmpty(…)/1" <<'E'
val m = [a: 1]
println(m.isEmpty)
E
t member-prop-as-method "s:2: 'size' is a property of maps: write m.size/1" <<'E'
val m = [a: 1]
println(m.size())
E
t member-set "s:2: 'size' is a member of maps, not a key: write m[\"size\"] = … for the key/1" <<'E'
val m = [a: 1]
m.size = 3
E
t member-key-method "s:2: 'filter' is a method of maps: write m.filter(…); for the key write m[\"filter\"]/1" <<'E'
val m = [filter: 1]
println(m.filter)
E
t member-sql "2 1 s:3: 'size' on a map read from data could be its field or its count: write m[\"size\"] for the field (null"\
" when missing), m.count() for the count/1" <<'E'
val r = sql { select 1 as size, 2 as path }
println(r[0].path, r[0]["size"])
println(r[0].size)
E
t member-record "3 a F(name=a, size=4) s:4: F has no property 'keys'/1" <<'E'
data class F(val name, val size)
val f = F("a", 3)
println(f.size, f.name, f.copy(size = 4))
println(f.keys)
E
t member-record-set "s:3: F has no property 'nope'/1" <<'E'
data class F(val name)
val f = F("a")
f.nope = 1
E
t member-list-hint "s:1:13: a list has no method 'size'; it is a property: write .size [D22]/2" <<'E'
println([1].size())
E
t member-list-prop-hint "s:2: a list has no property 'isEmpty'; it is a method: write .isEmpty()/1" <<'E'
val l = [1]
println(l.isEmpty)
E

# closed data classes, identity by declaration
t data-var "P(x=1, y=6) true P(x=2, y=6)/0" <<'E'
data class P(val x, var y = 0)
val p = P(1)
p.y = 5
p.y += 1
println(p, p == P(1, 6), p.copy(x = 2))
E
t data-val "s:3: P.x is a val; declare it var to change it, or make a changed copy: .copy(x = …)/1" <<'E'
data class P(val x)
val p = P(1)
p.x = 3
E
t data-by-decl "false true true false true/0" <<'E'
fun a() { data class P(val x)
return P(1) }
fun b() { data class P(val x)
return P(1) }
data class Q(val x)
println(a() == b(), a() == a(), [a()].contains(a()), Q(1) == [x: 1], Q(1).copy() == Q(1))
E

# hoisting: bodies of top-level functions see every top-level name; a block's functions know each other
t hoist-later-val "1/0" <<'E'
fun f() = y
val y = 1
println(f())
E
t hoist-later-val-early "s:1: 'f' is called before line 2 has run: it uses 'x', which gets its value there/1" <<'E'
println(f())
val x = 2
fun f() = x
E
t hoist-through-ready "5/0" <<'E'
fun g() { val q = h(); return q }
fun h() = w
val w = 5
println(g())
E
t hoist-top-code-still-ordered "s:1:9: unknown name 'z' [D5]/2" <<'E'
println(z)
val z = 1
E
t local-mutual "a/0" <<'E'
fun outer() {
  fun a(n) = if (n == 0) "a" else b(n - 1)
  fun b(n) = a(n)
  return a(3)
}
println(outer())
E
t local-before "s:2:11: 'a' is used before its definition on line 3; a function in a block exists from its definition on (the"\
" functions of a block may call each other) [D26]/2" <<'E'
fun outer() {
  println(a())
  fun a() = 1
}
outer()
E
t local-shadow-before "s:2:19: 'f' is used before its definition on line 3; a function in a block exists from its definition on"\
" (the functions of a block may call each other) [D26]/2" <<'E'
fun f() = 1
fun g() { println(f())
  fun f() = 2 }
g()
E
t local-stub "s:2: 'b' is called before its definition on line 4 has run/1" <<'E'
fun outer() {
  fun a() = b()
  println(a())
  fun b() = 1
}
outer()
E
t local-data-mutual "P(x=Q(y=1))/0" <<'E'
fun outer() {
  fun mk() = P(Q(1))
  data class Q(val y)
  data class P(val x)
  return mk()
}
println(outer())
E
t local-stub-value "1 1 true/0" <<'E'
fun outer() {
  fun a() = b
  val h = a()
  fun b() = 1
  println(b(), h(), h === b)
}
outer()
E
t local-default-later "1/0" <<'E'
fun outer() {
  fun a(x = b()) = x
  fun b() = 1
  return a()
}
println(outer())
E
t hoist-prelude-shadow "s:3:5: 'println' is used as the prelude's println in a function above (line 1); a top-level val of"\
" that name would take its place there: choose another name [D3]/2" <<'E'
fun f() { println("hi") }
f()
val println = 3
E
t hoist-prelude-plain "a/0" <<'E'
println("a")
val println = 3
E
t hoist-error-order "s:1:11: unknown name 'nosuch1' [D5]/2" <<'E'
fun f() = nosuch1
println(nosuch2)
E
t hoist-later-var "3/0" <<'E'
fun g() { y = 3 }
var y = 1
g()
println(y)
E
t hoist-later-destr "6/0" <<'E'
val (a, b) = [1, 2]
fun s() = a + b + c
val c = 3
println(s())
E

# strings count characters
t str-chars "11 13 é éll 6 dlröw olléh ··héllo wörld [é  ]/0" <<'E'
val s = "héllo wörld"
println(s.length, s.byteLength, s[1], s.substring(1, 4), s.indexOf("w"), s.reversed(), s.padStart(13, "·"), "[" + "é".padEnd(3) + "]")
E
t str-for "[a, é, €, 😀] 4 [240, 159, 152, 128]/0" <<'E'
val o = []
for (c in "aé€😀") o.add(c)
println(o, "aé€😀".length, "😀".bytes())
E
t str-invalid "4 4 [97, 162, 194, 98] [162] [97, 162] true/0" <<'E'
val bad = run { printf 'a\242\302b' }
var back = ""
for (c in bad) back += c
println(bad.length, bad.byteLength, bad.bytes(), bad[1].bytes(), bad.substring(0, 2).bytes(), back == bad)
E
t str-reversed-invalid "s:2: reversed() needs valid UTF-8: byte 1 is not part of a character/1" <<'E'
val bad = run { printf 'a\242\302b' }
println(bad.reversed())
E
t str-truncated "1 2 [195]/0" <<'E'
val half = run { printf '\303' }
println(half.length, (half + run { printf '\251' }).byteLength, half.bytes())
E
t str-overlong "2/0" <<'E'
println(run { printf '\300\257' }.length)
E
t str-pad-one "s:1: padStart pads with one character, not 2/1" <<'E'
println("a".padStart(3, "xy"))
E
t str-regex-pos "4 5 x [1, 2, 6] 6 a<éé>b<é>/0" <<'E'
val s = "héé x é"
val m = re { x }.find(s)
println(m.start, m.end, s.substring(m.start, m.end), re { é }.findAll(s).map { it.start }, re { é }.find(s, 3).start, re { é+ }.replace("aéébé") { "<" + it.value + ">" })
E
t str-long-loop "4000/0" <<'E'
val u = "abcdéfghij".repeat(4000)
var n = 0
for (i in 0 until u.length) { if (u[i] == "é") n++ }
println(n)
E

# strings: indexing, substring, indexOf against the walk of for (c in s), on random long strings with stray bytes
t str-property "bad 0/0" <<'E'
val raw = run { printf 'a é € 😀 \303 \251 \242 \355\240\200 \360\237 \364\220\200\200 z' }.split(" ")
var seed = 7
fun rnd(n) { seed = (seed * 1103515245 + 12345) % 2147483648
  return seed % n }
var bad = 0
for (t in 0 until 300) {
  var s = ""
  val k = rnd(120)
  for (j in 0 until k) s += raw[rnd(raw.size)]
  val cs = []
  for (c in s) cs.add(c)
  if (cs.size != s.length || cs.joinToString("") != s) bad++
  for (q in 0 until 6) {
    if (cs.size > 0) {
      val i = rnd(cs.size)
      if (s[i] != cs[i]) bad++
      val a = rnd(cs.size)
      val b = a + rnd(cs.size - a + 1)
      if (s.substring(a, b) != cs.drop(a).take(b - a).joinToString("")) bad++
      val first = cs.indexOf(cs[i])
      val got = s.indexOf(cs[i])
      if (got != first) bad++
    }
  }
}
println("bad", bad)
E
t str-empty-match-step "3 [0, 1, 2, 3]/0" <<'E'
val bad = run { printf '\303ab' }
println(bad.length, re { x* }.findAll(bad).map { it.start })
E
t str-part-of-char "-1 false false/0" <<'E'
val half = run { printf '\251' }
println("é".indexOf(half), "é".contains(half), half in "é")
E
t str-no-backslash-C "s:1: re: \\C (one byte) is not allowed; positions count characters/1" <<'E'
println(re { \C }.find("é"))
E
t str-index-length "s:1: index 1 is out of range (length 1)/1" <<'E'
println("é"[1])
E

# return, break, continue through try
t try-jumps "fin 1 fin 2 one caught 2 i 0 f0 f1 i 2 f2 f3 inner 7 0 2 out r0/0" <<'E'
fun f(x) {
  try {
    if (x == 1) return "one"
    val y = x / 0
    return "no"
  } catch (e) {
    return "caught " + x
  } finally {
    println("fin " + x)
  }
}
println(f(1), f(2))
fun g(): Int {
  for (i in 0..5) {
    try {
      if (i == 1) continue
      if (i == 3) break
      println("i " + i)
    } finally { println("f" + i) }
  }
  try { try { return 7 } finally { println("inner") } } catch (e) { }
  return 0
}
println(g())
for (k in 0..2) { try { try { if (k == 1) continue; println(k) } catch (e) { } } catch (e) { } }
fun h() { while (true) { try { try { break } catch (e) { } } catch (e) { } }; return "out" }
println(h())
fun nested() { for (i in 0..1) { try { for (j in 0..3) { try { if (j == 1) break } catch (e) {} } ; return "r" + i } catch (e) {} }; return "end" }
println(nested())
E
t try-finally-return "s:2:21: no return inside a finally [D17]/2" <<'E'
fun f() {
  try { } finally { return 1 }
}
E
t try-finally-break "s:2:21: 'break' outside a loop (a finally is in between) [D16]/2" <<'E'
for (i in 0..1) {
  try { } finally { break }
}
E
t try-top-return "s:2:3: no return at the top level; use exit(n) [D17]/2" <<'E'
try {
  return 1
} catch (e) { }
E
t try-return-lines "s:3: division by zero/1" <<'E'
fun f() {
  try {
    val x = 1 / 0
    return x
  } finally {
  }
}
f()
E
