# SPDX-License-Identifier: MIT
import itertools as i
print(list(i.islice(i.count(4, 3), 1, 8, 2)), list(i.batched(range(5), 2)))
print(list(i.accumulate([1, 2], initial=5)), list(i.pairwise(range(4))))
print(list(i.chain.from_iterable([[1], [2, 3]])), list(i.zip_longest([False], [2,3])))
print([(k,list(g)) for k,g in i.groupby([1,1,2,1])])
a,b = i.tee(range(3))
print(next(a), list(b), list(a))
print(list(i.permutations(range(3), 2)), list(i.combinations(range(3), 2)))
print(list(i.product(range(2),repeat=2)), list(i.combinations_with_replacement(range(2),2)))
assert list(i.combinations(range(40),40)) == [tuple(range(40))]
assert list(i.islice(i.cycle([1, 2]), 5)) == [1,2,1,2,1]
assert list(i.repeat(False,2)) == [False,False]
assert list(i.compress([1,2,3], [0,1,1])) == [2,3]
assert list(i.dropwhile(lambda v:v<2,[1,2,1])) == [2,1]
assert list(i.takewhile(bool, [1,2,0])) == [1,2]
assert list(i.filterfalse(None, [1,2,0])) == [0]
assert list(i.starmap(pow, [(2,3)])) == [8]
assert list(i.chain([1],[2])) == [1,2]
try:
    list(i.batched(range(5), 2, strict=True))
except ValueError as e:
    assert str(e) == "batched(): incomplete batch"
else:
    assert False
