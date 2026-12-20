# SPDX-License-Identifier: MIT
# The spellings on the left intentionally contain decomposed code points.
á = 1
Ǻ = 2
ạ́ = 3
각 = 4
가 = 5
한글 = 6
ｶﾞ = 7
print(á, Ǻ, ạ́, 각, 가, 한글, ガ)
print("á" in globals(), "á" in globals())
print(f"{á=}", f"{가=}", f"{ｶﾞ=}")
def f(γ):
    return γ
print(f(γ=9))
