# SPDX-License-Identifier: MIT
import _codecs
import _collections
import _functools
import _io
import _weakref
import codecs
import collections
import functools
import io
import weakref

for primitive, public, names in (
    (_codecs, codecs, ('encode', 'decode', 'lookup', 'register')),
    (_collections, collections, ('deque', 'defaultdict', 'OrderedDict')),
    (_functools, functools, ('partial', 'reduce', 'cmp_to_key')),
    (_io, io, ('BytesIO', 'StringIO', 'FileIO', 'open')),
    (_weakref, weakref, ('ref', 'proxy', 'ReferenceType')),
):
    assert primitive is not public
    for name in names:
        assert getattr(primitive, name) is getattr(public, name)
assert _codecs.decode(_codecs.encode('hello', 'utf-8'), 'utf-8') == 'hello'
assert list(_collections.deque([1, 2])) == [1, 2]
assert _functools.reduce(lambda a, b: a + b, [1, 2, 3]) == 6
assert _io.BytesIO(b'hello').read() == b'hello'
print('native module facades')
