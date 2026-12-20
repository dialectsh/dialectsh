# SPDX-License-Identifier: MIT
import heapq, textwrap, warnings
print(list(heapq.merge([1, 3], [2], reverse=0)))
print(textwrap.wrap("abcdef", 3, break_long_words=[]))
with warnings.catch_warnings(record=0) as result:
    print(result is None)
with warnings.catch_warnings(record=True) as caught:
    warnings.simplefilter("ignore")
    warnings.simplefilter("always", append=0)
    warnings.warn("shown")
    print(len(caught))
