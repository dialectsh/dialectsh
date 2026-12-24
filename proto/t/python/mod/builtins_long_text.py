# SPDX-License-Identifier: MIT
# Long texts made to be read again from every place in them. The limit is processor time, far above what one pass
# needs and far below what passes from every place take.
import base64
import configparser
import decimal
import difflib
import email
import email.header
import email.utils
import fractions
import html.parser
import json
import ntpath
import posixpath
import re
import string
import textwrap
import time
import urllib.request
import xml.etree.ElementTree as ET

N = 150000


class Page(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.count = 0

    def handle_starttag(self, tag, attrs):
        self.count += 1 + len(attrs)

    def handle_data(self, data):
        self.count += len(data)


def page(text, size=None):
    p = Page()
    for i in range(0, len(text), size or len(text)):
        p.feed(text[i:i + (size or len(text))])
    p.close()
    return p.count


def xml_pieces(text):
    p = ET.XMLParser()
    for i in range(0, len(text), 64):
        p.feed(text[i:i + 64])
    try:
        p.close()
    except ET.ParseError as e:
        return str(e).split(":")[0]


def config(text):
    c = configparser.ConfigParser()
    c.read_string(text)
    return len(c["a"]["x"])


def case(name, f, *args):
    begin = time.process_time()
    try:
        result = f(*args)
    except Exception as e:
        result = type(e).__name__
    spent = time.process_time() - begin
    print(name, result if len(repr(result)) < 60 else len(result), "ok" if spent < 12 else "slow: %.1f s" % spent)


blanks = "1" + " " * N + "2"
case("complex blanks", complex, blanks)
case("Decimal blanks", decimal.Decimal, blanks)
case("Decimal digits", decimal.Decimal, "1" * N + "x")
case("Fraction blanks", fractions.Fraction, blanks)
case("Decimal zeros", lambda: decimal.Decimal("1" + "0" * N + "1").normalize().adjusted())
case("html quotes", page, "<a b='" * (N // 6))
case("html attributes", page, "<a " + "b=\"c\"" * (N // 5) + ">")
case("html script", page, "<script>" + "<!--" * (N // 4))
case("html open tag in pieces", page, "<a " + "b=c " * (N // 4), 64)
case("html comment in pieces", page, "<!--" + "x" * N, 64)
case("html script in pieces", page, "<script>" + "x" * N, 64)
case("wrap long word", lambda: len(textwrap.wrap("a" * N)))
case("wrap in one line", lambda: len(textwrap.wrap("a" * N, N - 1)))
case("wrap dashes", lambda: len(textwrap.wrap("a--b" * (N // 4))))
case("wrap hyphens", lambda: len(textwrap.wrap("aa-aa" * (N // 5))))
case("config blanks", config, "[a]\nx=a" + " " * N + "b")
case("config lines", config, "[a]\nx=1" + "\n 2" * (N // 3))
case("json line", json.loads, "a" * N + "\n")
case("header words", lambda: len(email.header.decode_header("=?a?q?x" * (N // 20))))
case("header same charset", lambda: len(email.header.decode_header("=?utf-8?q?a?= " * (N // 14))))
case("message blanks", lambda: len(email.message_from_string("A: b" + " " * N + "x\n\n").as_string()))
case("parsedate digits", email.utils.parsedate_to_datetime, "1" * N)
case("ntpath", lambda: ntpath.split("a" + "/" * N + "b"))
case("posixpath", lambda: posixpath.splitext("a" + "/" * N + "b.c")[1])
case("base64", lambda: base64.b64decode("QUFB" + "=" * N + "QUFB"))
case("re error column", re.compile, "\n" + "a" * N + "(")
case("template error", string.Template("a" * N + "\n$").substitute)
case("http list", lambda: len(urllib.request.parse_http_list('"' + "a" * N)[0]))
case("diff blanks", lambda: len(list(difflib.ndiff(["a" + " " * 500 + "b\n"], ["a" + " " * 500 + "c\n"]))))
case("xml text and comments", lambda: len(ET.fromstring("<a>" + "x<!---->" * (N // 2) + "</a>").text))
case("xml sections", lambda: len(ET.fromstring("<a>" + "<![CDATA[x]]>" * (N // 2) + "</a>").text))
case("xml value in pieces", xml_pieces, "<a x='" + "y" * N * 4)
case("xml reference in pieces", xml_pieces, "<a>&" + "x" * N * 4)
