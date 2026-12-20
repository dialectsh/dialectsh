# SPDX-License-Identifier: MIT
def action():
    try:
        raise ValueError("original")
    finally:
        print("finished")
        raise TypeError("replacement")


action()
