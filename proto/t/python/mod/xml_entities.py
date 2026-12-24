# SPDX-License-Identifier: MIT
# Entities, defaults of attributes and empty sections: what stands in the tree, and what is an error.
import xml.etree.ElementTree as ET
from xml.parsers import expat


def tree(text):
    try:
        e = ET.fromstring(text)
        return sorted(e.attrib.items()), e.text, [c.tail for c in e]
    except ET.ParseError as e:
        return e.code, str(e)


def events(text):
    p, seen = expat.ParserCreate(), []
    p.buffer_text = True
    p.StartElementHandler = lambda name, attributes: seen.append(repr(sorted(attributes.items())))
    p.CharacterDataHandler = seen.append
    try:
        for c in text:
            p.Parse(c, False)
        p.Parse("", True)
        return "".join(seen)
    except expat.ExpatError as e:
        return e.code, str(e)


HEADS = "", '<?xml version="1.0" standalone="yes"?>', '<?xml version="1.0" standalone="no"?>'
ENTITIES = """
<!ENTITY e SYSTEM "f">
<!ENTITY e "v">
<!ENTITY e "a&#38;lt;b">
<!ENTITY e "a&lt;b&#38;#38;">
<!ENTITY e "&f;x&f;"><!ENTITY f "y&g;"><!ENTITY g "&amp;">
<!ENTITY e "&f;"><!ENTITY f "&e;">
<!ENTITY e "&f;"><!ENTITY f SYSTEM "f">
<!ENTITY e "&#38;">
<!ENTITY e "&#38;bad">
<!ENTITY e "a]]&#62;b">
<!ENTITY e "">
<!ENTITY e "x"><!ENTITY e "y">
""".split("\n")[:-1] + ['<!ENTITY e " a\n\tb&#10;c&#9;d&#38;#10;">']
for entity in ENTITIES:
    print(repr(entity))
    for head in HEADS:
        for external in "", ' SYSTEM "d"':
            start = "%s<!DOCTYPE a%s [%s]>" % (head, external, entity)
            for body in '<a x="1&e;2"/>', "<a>1&e;2</a>":
                print("   ", tree(start + body), events(start + body))

LISTS = """
b CDATA "1" c CDATA "2"
b (x | y) "x" c (x|y) "y"
b (x|y) #REQUIRED c NMTOKENS " p  q " d CDATA #IMPLIED e CDATA #FIXED "z"
b NOTATION (n|m) 'n' c ID #IMPLIED d CDATA "'"
b CDATA "1" b CDATA "2" c CDATA "3"
b CDATA " s  t" c CDATA "&#10;&v;" d NMTOKENS "&v;"
b CDATA "1" c CDATA "&w;"
b CDATA "1" c CDATA "<"
b CDATA #IMPLIED b CDATA "2"
""".split("\n")[1:-1]
for text in LISTS:
    for body in "<a/>", '<a b=" 5  6 " c="7"/>':
        print(text, tree('<!DOCTYPE a [<!ENTITY v " v\nw "><!ATTLIST a %s>]>%s' % (text, body)))

for text in ("<a><![CDATA[]]></a>", "<a><![CDATA[]]>x</a>", "<a><b/><![CDATA[]]></a>", "<a><![CDATA[ ]]></a>", "<a></a>",
             "<a><!--x--></a>"):
    print(text, tree(text), repr(events(text)))
