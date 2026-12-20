# SPDX-License-Identifier: MIT
scores = {"b": 5, "a": 5, "c": 9}
print(sorted(scores, key=lambda k: (-scores[k], k)))
