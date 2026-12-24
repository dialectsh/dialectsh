# SPDX-License-Identifier: MIT
# A long token that comes in many pieces, each with what could be its end but is not, and long folded header lines: the
# time must grow with the length alone. The limit is far above what is needed, and far below what a search from the
# beginning takes for each piece.
import email
import html.parser
import time
import xml.etree.ElementTree as ET

N = 1200000


def case(name, f, *args):
    begin = time.process_time()
    result = f(*args)
    spent = time.process_time() - begin
    print(name, result, "ok" if spent < 3 else "slow: %.1f s" % spent)


def page(text, convert=True):
    p, tags, data = html.parser.HTMLParser(convert_charrefs=convert), [], []
    p.handle_starttag = lambda tag, attributes: tags.append(len(attributes))
    p.handle_data = lambda text: data.append(len(text))
    for i in range(0, len(text), 128):
        p.feed(text[i:i + 128])
    p.feed("'>x")
    p.close()
    return tags, sum(data)


def tree(text):
    p = ET.XMLParser()
    try:
        for i in range(0, len(text), 128):
            p.feed(text[i:i + 128])
        p.close()
    except ET.ParseError as e:
        return e.code, e.position


def subject(text):
    return len(email.message_from_string("Subject: " + text + "\n\nx")["Subject"].split())


for name, start, part in (("value", "<a x='", ">"), ("comment", "<!--", ">"), ("section", "<a><![CDATA[", "]>"),
                          ("instruction", "<?p ", ">"), ("attributes", "<a ", "x='>' "),
                          ("document type", "<!DOCTYPE a [", "<!--" + ">" * 60 + "-->"),
                          ("entity", "<!DOCTYPE a [<!ENTITY a '", ">")):
    case("xml " + name, tree, start + part * (N // len(part)))
for name, start, part in ("value", "<a b='", ">"), ("section", "<![CDATA[", "]>"), ("text", "", "&a"):
    case("html " + name, page, start + part * (N // len(part)))
case("html attributes", page, "<a " + "x='>' " * (N // 24))
for start, part in ("<title>", "a"), ("<textarea>", "a "), ("&", "a"), ("&#", "1"):
    case("html, references not converted: " + start, page, start + part * (N // len(part)), False)
for part in "\n ", "\n a":
    case("header folded with " + repr(part), subject, part * (N // len(part)))
