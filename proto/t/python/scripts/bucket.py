# SPDX-License-Identifier: MIT
groups = {}
for word in "a bb c dd eee".split():
    groups.setdefault(len(word), []).append(word)
print(groups)
