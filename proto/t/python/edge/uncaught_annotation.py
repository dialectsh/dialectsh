# SPDX-License-Identifier: MIT
def fail():
    raise ValueError("annotation")


def outer():
    def inner(
        value: fail() = print("default")
    ) -> print("unreached"):
        pass


outer()
