# SPDX-License-Identifier: MIT
import gc, warnings
async def unused():
    pass
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter('always')
    unused().close()
    unused()
    gc.collect()
    gc.collect()
    print([(w.category.__name__, str(w.message)) for w in seen])
