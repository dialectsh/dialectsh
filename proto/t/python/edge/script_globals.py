# SPDX-License-Identifier: MIT
# a script's module namespace: the names CPython gives __main__ (not __loader__, which this frontend lacks)
for name in ("__name__", "__doc__", "__package__", "__spec__", "__builtins__"):
    print(name, name in globals())
print(__name__, __doc__, __package__, __spec__)
