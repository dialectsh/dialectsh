# SPDX-License-Identifier: MIT
import codecs, copyreg, sys, types

assert isinstance(sys, types.ModuleType)
assert isinstance(len, types.BuiltinFunctionType)
assert isinstance(lambda: None, types.FunctionType)
assert isinstance((x for x in []), types.GeneratorType)
copyreg.pickle(int, str)
assert copyreg.dispatch_table[int] is str
assert codecs.BOM_UTF16_LE == b'\xff\xfe'
assert codecs.BOM_UTF16_BE == b'\xfe\xff'
print(codecs.utf_8_decode(b'abc\xc3'), codecs.utf_8_decode(b'\xc3\xa9'))
