# SPDX-License-Identifier: MIT
from ast import literal_eval
print([literal_eval(s) for s in ("0xa", "12", "-1.2e3", "None", "True")])
