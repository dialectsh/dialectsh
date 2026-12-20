# SPDX-License-Identifier: MIT
import html
from html.parser import HTMLParser
print(html.unescape("&#65xyz &gtmore &notin;"))
class Reader(HTMLParser):
    def handle_data(self, s): print("text", s)
    def handle_starttag(self, name, attrs): print(name, attrs)
    def unknown_decl(self, s): print("decl", s)
    def handle_comment(self, s): print("comment", s)
p = Reader()
p.feed('<x a=one/><![CDATA[2>1]]><!--hi--><script>x</scriptx>')
p.feed('</script>')
p.close()
