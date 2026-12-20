# SPDX-License-Identifier: MIT
class Item:
    def __str__(self):
        return "item"

    def __repr__(self):
        return "Item()"

    def __rmod__(self, value):
        return "reflected", value


class Count:
    def __int__(self):
        return -9

    def __index__(self):
        return -15


item = Item()
print("%s %r %d %d %%" % (item, item, -5.9, True))
print("«%s»" % item, 12 % item)
print("%r" % ((1, 2),), "%s" % [1, 2], "%d" % Count())
print("%x %x %x %x" % (True, -255, Count(), -9223372036854775808))
print("%%" % (), "plain" % {}, "plain" % [])
template = "%s"
template %= "ready"
print(template, -9 % 4)

for template, values in [
    ("%s %r", (1,)), ("%s", (1, 2)), ("%%", 1),
    ("%d", "3"), ("%x", 3.5), ("%", ()), ("%q", 9),
]:
    try:
        print(template % values)
    except (TypeError, ValueError) as error:
        print(type(error).__name__)

print("%(who)-6.2s %(count)+05d %(size)#08X" % {"who": "kůň", "count": -2, "size": 513})
print("%*.*s %.*f %c" % (-6, 2, "🐍🐍🐍", 3, 1 / 8, 0x1f40d))
class Mapping:
    def __getitem__(self, key):
        print("read", key)
        return key

print("%(a(b)c)s %(next)r" % Mapping())
for fmt, args in [("%(one)s %s", {"one": "hello"}), ("%(-", {}), ("%c", -1), ("%c", 2**100)]:
    try:
        print(fmt % args)
    except Exception as e:
        print(type(e).__name__)
