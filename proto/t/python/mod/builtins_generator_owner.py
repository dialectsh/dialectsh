# SPDX-License-Identifier: MIT
# A for loop closes a generator on break only when it owns it: one that a name, a container or an alias still
# refers to goes on after the loop (spec/20, generator finalisation). Closed explicitly: the differential runner
# keeps the module namespace, so shutdown cleanup would differ from a plain run.
def gen(tag):
    try:
        for i in range(5):
            yield i
    finally:
        print("finally", tag)

g = gen("named")
for x in g:
    if x == 1:
        break
print("after break, next:", next(g))
holder = [gen("held")]
for x in holder[0]:
    break
print("held continues:", list(holder[0]))
def fresh():
    for x in gen("fresh"):
        if x == 0:
            break
    print("after fresh loop")
fresh()
it = iter(gen("iter"))
for x in it:
    break
print("iter alias continues:", next(it))
it.close()
g.close()
print("end")
