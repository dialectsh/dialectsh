# SPDX-License-Identifier: MIT
import configparser as c
for mode, value in [(c.BasicInterpolation(), '60%'), (c.ExtendedInterpolation(), '${x:y:z} end'), (c.ExtendedInterpolation(), '${open')]:
    p = c.ConfigParser(interpolation=mode)
    p.read_string('[test]\na='+value)
    try:
        p.get('test','a')
    except c.InterpolationSyntaxError as e:
        print(e)
