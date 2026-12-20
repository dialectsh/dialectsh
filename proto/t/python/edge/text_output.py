# SPDX-License-Identifier: MIT
print("x\x00é\udc80\udcff")
try:
    print("before", "\udc7f", "after")
except UnicodeEncodeError:
    print("encoding error")
