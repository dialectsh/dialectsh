# SPDX-License-Identifier: MIT
print("{{{!r:>{}}}} {}".format("a", 9, False))
print("{who}: {1:.{0}f} {who!a}".format(3, 10.25, who="café"))
print("{:2} {:0>4} {flag}".format(6, "x", flag=False))
print("%#.4g @ %.2f = %E" % (8.5, 23.625, 2))
for template in ("{0} {}", "{} {1}", "{absent}", "}", "{", "{:>{}", "{!k}", "{2}"):
    try:
        print(template.format(1, 2))
    except (ValueError, KeyError, IndexError) as err:
        print(type(err).__name__)
print("%.f" % 11.6, "%#.g" % 0.125)
