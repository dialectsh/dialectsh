# SPDX-License-Identifier: MIT
for n in [-300, -1, 257]:
    data = n.to_bytes(2, "little", signed=True)
    print(data.hex(), int.from_bytes(data, "little", signed=True))
