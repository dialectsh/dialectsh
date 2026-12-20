# SPDX-License-Identifier: MIT
import configparser as c

p = c.ConfigParser()
for f in (lambda: p.get('missing', 'x'),
          lambda: p.read_string('[a]\nk=1\nK=2', source='file'),
          lambda: p.add_section('a')):
    try:
        f()
    except c.Error as e:
        print(e.args, str(e))
