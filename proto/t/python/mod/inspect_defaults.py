# SPDX-License-Identifier: MIT
import codecs, collections, inspect, locale, warnings, types
for f in (collections.Counter.update, collections.UserList.pop, codecs.StreamReader.__exit__,
          types.MappingProxyType.get, types.MappingProxyType({}).get, warnings.simplefilter, locale.atof):
    print(inspect.signature(f))
