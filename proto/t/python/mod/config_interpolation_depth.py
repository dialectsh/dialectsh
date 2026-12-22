# SPDX-License-Identifier: MIT
import configparser as cp

p = cp.ConfigParser()
p['paths'] = {'p0': 'root'}
for i in range(1, 12):
    p['paths'][f'p{i}'] = f'%(p{i-1})s/x'
print(p['paths']['p10'])
try:
    print(p['paths']['p11'])
except cp.InterpolationDepthError:
    print('depth')
for setting in (False, cp.BasicInterpolation, 3):
    try:
        cp.ConfigParser(interpolation=setting)
    except TypeError:
        print('bad setting')
