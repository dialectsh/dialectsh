# SPDX-License-Identifier: MIT
lookup = {"a": 1, "b": 2, "c": 1}
print({v: k for k, v in lookup.items()})
