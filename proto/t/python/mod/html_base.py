# SPDX-License-Identifier: MIT
import _markupbase
from html.parser import HTMLParser
p = HTMLParser()
p.feed("a\nb")
print(isinstance(p, _markupbase.ParserBase), p.getpos())
