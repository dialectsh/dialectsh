# SPDX-License-Identifier: MIT
from _suggestions import _generate_suggestions as suggest


class Word(str):
    pass


word = Word("amount")
print(suggest(["amunt", word], "amunt") is word)
print(suggest(["abc", "adc"], "aac"))
print(suggest(["a" * 60], "a" * 59))
print(suggest(["name"] * 750, "nam"))
for items in [("count",), ["count", 1]]:
    try:
        suggest(items, "coun")
    except TypeError as exc:
        print(exc)
