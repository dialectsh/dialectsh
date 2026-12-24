# SPDX-License-Identifier: MIT
# Processing instructions, declarations and "&#" at the end and with quotes in them: nothing of the text is lost.
from html.parser import HTMLParser


class Show(HTMLParser):
    def note(self, kind, text):
        self.seen.append((kind, text))

    def handle_starttag(self, tag, attrs): self.note("start", (tag, attrs))
    def handle_endtag(self, tag): self.note("end", tag)
    def handle_data(self, data): self.note("data", data)
    def handle_comment(self, data): self.note("comment", data)
    def handle_decl(self, data): self.note("decl", data)
    def handle_pi(self, data): self.note("pi", data)
    def handle_charref(self, name): self.note("charref", name)
    def handle_entityref(self, name): self.note("entity", name)


for text in ["a<?x y='1", "<?", "<?a='b><i>", "<!x='a><b>c", "<!DOCTYPE a='b><p>'", "a&#", "a&#x", "a&#;b", "&#x;<b>", "&#q<i>t", "<a b='>'>c", "x&#65", "a&b"]:
    for convert in (True, False):
        parser = Show(convert_charrefs=convert)
        parser.seen = []
        parser.feed(text)
        parser.close()
        print(text, convert, parser.seen)
