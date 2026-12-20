# SPDX-License-Identifier: MIT
from xml.etree.ElementTree import XMLPullParser
p = XMLPullParser(("start-ns", "start", "end", "end-ns", "comment", "pi"))
it = p.read_events()
p.feed("<r xmlns='u'><c")
print(next(it), next(it)[1].tag)
p.feed(" a='>'/>a&amp;b<!--ok--><?p hi?></r>")
p.close()
for event, node in it:
    print(event, getattr(node, "text", None), getattr(node, "tail", None))
