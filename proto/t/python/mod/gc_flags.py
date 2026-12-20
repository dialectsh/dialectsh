# SPDX-License-Identifier: MIT
import gc
gc.disable()
print(gc.isenabled(), gc.collect() >= 0)
gc.enable()
print(gc.isenabled())
