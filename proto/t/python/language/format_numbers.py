# SPDX-License-Identifier: MIT
for n in [12.0, 123.0, 0.0, 1.0, 1234567.9, float('inf'), float('nan'), -0.123,
          -0.0, -0.00001, 0.00123, 1e-5, 1.0e18, 99999.0, 2.0e9, 1.25, 124.59,
          2**60, -123456, 123, True, False]:
    for k in ['.3', '.0', '.1', '#.3', '010,.2f', 'z.1f', 'z', 'z.0f', '#', '.5g',
              '+.2e', '+*', '+#020_x', '_', 'n', '+n', '04c', '010,', '^9,',
              '0=10,', '012_f', 'z.0%', 'z.1e', '+z.1f', ',.2g', ',.2f', ',.1%',
              'z.3g', 'z.3', '+z']:
        try:
            print(repr(n), k, repr(format(n, k)))
        except Exception as e:
            print(repr(n), k, type(e).__name__)

for v in [0, 4, -128, True, -1.7, -0.0, 1.5, 2**60, 0.2, "kůň", "🐍", b'abc', None]:
    for c in "srdxaiuoXeEfFgGc":
        for modifier in ["", "+08", "-6.2", "#10", "#.0", "03.1"]:
            fmt = "%" + modifier + c
            try:
                print(v, fmt, repr(fmt % v))
            except Exception as e:
                print(v, fmt, type(e).__name__)
