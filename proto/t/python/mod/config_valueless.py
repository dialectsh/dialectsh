# SPDX-License-Identifier: MIT
import configparser as cp
import io

p = cp.ConfigParser(allow_no_value=1, interpolation=cp.ExtendedInterpolation())
p.read_string('[build]\nfast\ntext = x${fast}y')
p.set('build', 'quiet')
print(p['build']['fast'], p['build']['text'])
buf = io.StringIO()
p.write(buf)
print(repr(buf.getvalue()))
try:
    p.read_string('[test]\nflag\n  continued')
except cp.MultilineContinuationError as exc:
    print(exc.source, exc.lineno, exc.line)
