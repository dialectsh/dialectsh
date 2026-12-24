# SPDX-License-Identifier: MIT
# References to entities outside the document: the handler and its arguments, what is an error, what is left out. And how
# much text entities may add.
import xml.etree.ElementTree as ET
from xml.parsers import expat

DECLARED = ('<!ENTITY u SYSTEM "x" NDATA n>', '<!ENTITY u PUBLIC "p  p" "x" NDATA n>', '<!ENTITY u SYSTEM "x&amp;y">',
            "<!ENTITY u PUBLIC ' -//p  q//' 'x'>", '<!ENTITY u "1&v;2"><!ENTITY v SYSTEM "x">',
            '<!ENTITY u "ok"><!ENTITY u SYSTEM "x">', '<!ENTITY u SYSTEM "x"><!ENTITY u "ok">', '<!ENTITY % p SYSTEM "y">%p;', "")


def run(text, answer=None, separator=None, base=None):
    p, seen = expat.ParserCreate(None, separator), []
    p.CharacterDataHandler = lambda t: seen.append(seen.pop() + t if seen and type(seen[-1]) is str else t)
    p.StartElementHandler = lambda name, attributes: seen.append([name])
    if base:
        p.SetBase(base)

    def external(context, *names):
        seen.append((sorted(context.split("\f")), *names, p.CurrentLineNumber, p.CurrentColumnNumber))
        return 1 // 0 if answer == "raise" else answer

    if answer is not None:
        p.ExternalEntityRefHandler = external
    try:
        return p.Parse(text, True), seen
    except (expat.ExpatError, TypeError, ZeroDivisionError) as e:
        return getattr(e, "code", None), str(e), seen


for declared in DECLARED:
    print(declared)
    for body in "<a>before &u; after</a>", '<a b="&u;"/>', "<a>\n&u;<b/>&u;</a>":
        text = "<!DOCTYPE a [" + declared + "]>" + body
        print("   ", run(text))
        for answer in 1, 0, "no number", "raise":
            print("   ", answer, run(text, answer))
        try:
            print("   ", ET.tostring(ET.fromstring(text)))
        except ET.ParseError as e:
            print("   ", e.code, e)
text = '<!DOCTYPE a [<!ENTITY u SYSTEM "x">]><a xmlns="n1" xmlns:p="n2"><b xmlns:q="n3" xmlns="">&u;</b>&u;</a>'
print(run(text, 1, " ", "base"))

# Entities may add 8 MB, and more only up to a hundred times what was read. Defaults are not text that is added.
laughs = "".join('<!ENTITY a%d "%s">' % (i, "&a%d;" % (i - 1) * 10) for i in range(1, 10))
for name, declared, body in (
        ("nested", '<!ENTITY a0 "lol">' + laughs, "&a9;"), ("a few nested", '<!ENTITY a0 "lol">' + laughs, "&a3;"),
        ("short text, long entity", '<!ENTITY e "%s">' % ("x" * 10000), "&e;" * 900),
        ("long text", '<!ENTITY e "%s">' % ("Example Corporation " * 5), "&e; and text\n" * 90000),
        ("defaults", '<!ATTLIST r c CDATA "%s">' % ("d" * 3000), "<r/>" * 3000)):
    try:
        tree = ET.fromstring("<!DOCTYPE t [" + declared + "]><t>" + body + "</t>")
        print(name, len(tree.text or ""), len(tree), sum(len(e.get("c")) for e in tree))
    except ET.ParseError as e:
        print(name, e.code, str(e).split(":")[0])
