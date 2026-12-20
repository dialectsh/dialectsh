# SPDX-License-Identifier: MIT
for n in (1, 2):
    for i in [0, 1, 2]:
        try:
            if i == 0:
                continue
            if i == n:
                break
        finally:
            print(i)
    else:
        print("inner else")
else:
    print("outer else")

i = 3
while i > 0:
    try:
        i -= 1
        continue
    finally:
        print(i)
else:
    print("while else")
