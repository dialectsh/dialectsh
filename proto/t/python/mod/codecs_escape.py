# SPDX-License-Identifier: MIT
import codecs
print([codecs.lookup(s).name for s in ("US-ASCII", "utf8", "latin1")])
text = "a\tλ\\\n🐱"
print(text.encode("unicode-escape"))
print(text.encode("unicode-escape").decode("unicode-escape") == text)
print(br"\101\x42\u0043".decode("unicode-escape"))
