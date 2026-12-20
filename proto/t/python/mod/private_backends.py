# SPDX-License-Identifier: MIT
import _operator, _sqlite3, sqlite3, _compat_pickle, _strptime, pickle, dis
print(_operator._compare_digest(b'a', b'a'), _operator.add(1, 2))
print(_sqlite3.connect is sqlite3.connect)
print(_compat_pickle.IMPORT_MAPPING['copy_reg'])
print(_strptime._strptime_time('2020', '%Y').tm_year)
print(pickle._loads(pickle.dumps(42)))
print(dis.Positions(3).lineno)
