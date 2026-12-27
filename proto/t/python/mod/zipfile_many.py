# SPDX-License-Identifier: MIT
# reading every member of a zip archive takes time in proportion to their number (ratios of processor time only)
import io, time, zipfile

def archive(n):
    b = io.BytesIO()
    with zipfile.ZipFile(b, 'w') as z:
        for i in range(n):
            z.writestr('f%d' % i, str(i))
    return b

def spent(b):
    best = None
    for _ in range(2):
        z = zipfile.ZipFile(b)
        t = time.process_time()
        n = sum(len(z.read(name)) for name in z.namelist())
        t = time.process_time() - t
        best = t if best is None else min(t, best)
    return best, n

few, some = spent(archive(5000))
many, all = spent(archive(20000))
print(some, all, many < 8 * few + 0.2 or (few, many))

# a name that is there twice is the last one; one that is not there; reading while writing
b = io.BytesIO()
with zipfile.ZipFile(b, 'w') as z:
    for text in 'one', 'two':
        import warnings
        with warnings.catch_warnings():
            warnings.simplefilter('ignore')
            z.writestr('a', text)
z = zipfile.ZipFile(b)
print(z.namelist(), z.read('a'))
try:
    z.read('b')
except KeyError:
    print('KeyError')
