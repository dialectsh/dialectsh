# SPDX-License-Identifier: MIT
import unicodedata as u
for alias in ('SP','NBSP','BOM'):
    print(u.name(u.lookup(alias)))
