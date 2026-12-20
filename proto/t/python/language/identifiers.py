# SPDX-License-Identifier: MIT
# Source names normalize, character strings and debug spellings stay intact.
zmĳe = "viper"
příliš = 3
řeřicha = 4
K = 5
𝑥２ = 6
print(snake, příliš, řeřicha, K, x2)
print(f"{K = }", "K" in globals(), "K" in globals())
print([π ** 2 for π in range(3)])

def ｄｅｆ(ｉｆ):
    return ｉｆ

print(ｄｅｆ(ｉｆ=7), ｄｅｆ.__name__)
def příklad(ﬁle, /, *, µ=2):
    def přičti(č):
        nonlocal μ
        μ += č
        return file + µ
    return přičti
krok = příklad(10, μ=4)
print(krok(1), krok(2))

class 例:
    def __init__(self):
        self.__K = 42

obj = 例()
print(obj._例__K, hasattr(obj, "_例__K"), vars(obj))
match {"č": 1}:
    case {"č": číslo}:
        print(číslo)
