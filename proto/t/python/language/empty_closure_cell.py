# SPDX-License-Identifier: MIT
def outer():
    def inner():
        return pending
    try:
        inner()
    except NameError as error:
        print(error.name, str(error))
    pending = 1
outer()
