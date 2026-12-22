# SPDX-License-Identifier: MIT
import configparser as c, io
p = c.ConfigParser(allow_unnamed_section=[1])
p.read_string('[color]\ngreen=5')
p.read_string('name=willow')
p.read_string('age=8')
print(p.sections(), p[c.UNNAMED_SECTION], p['color'])
s = io.StringIO()
p.write(s)
print(repr(s.getvalue()))
