# SPDX-License-Identifier: MIT
for line in [" host = localhost ", "debug", "key=a=b"]:
    key, _, value = line.partition("=")
    print(key.strip(), value.strip() or "yes")
