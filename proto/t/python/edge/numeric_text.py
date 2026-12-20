# SPDX-License-Identifier: MIT
for text in ["\u2003-４２\u00a0", "१२_३", "𝟜𝟝", "0b١_٠", "３.1_4", "_42", "1._2", "⅓", "²", "٣e_1"]:
    for constructor in (int, float, complex):
        try:
            print(constructor(text))
        except ValueError:
            print("invalid")
print(int("٠xＦ".replace("Ｆ", "f"), 0), int("०b١_٠", 2))
