# SPDX-License-Identifier: MIT
from string import Template
class Key(Template):
    delimiter = "@"
    idpattern = "[a-z]+"
    braceidpattern = "[A-Z]+"
    flags = 0
s = Key("@name @@ @{NAME}")
print(s.get_identifiers(), s.substitute(name="a", NAME="b"))
print(Template("$123").is_valid())
import re
class Compiled(Template):
    pattern = re.compile(r"@(?P<named>\w+)")
print(Compiled("@a").substitute(a=5))
