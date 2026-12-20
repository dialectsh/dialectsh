# SPDX-License-Identifier: MIT
from html.parser import HTMLParser
class Parser(HTMLParser):
    def handle_starttag(self, name, attrs): print(name, attrs, self.getpos())
    def handle_endtag(self, name): print('/', name)
    def handle_data(self, text): print(text)
    def handle_comment(self, text): print('!',repr(text))
p = Parser()
p.feed('<P id="a&amp;')
p.feed('b" CHECKED>Hello &amp; world<br/><!-- hi --></P>')
p.close()
