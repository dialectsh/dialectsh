# SPDX-License-Identifier: MIT
from email import _encoded_words as ew
print(ew.decode('=?utf-8?q?hello_world?='))
print(ew.decode_b(b'YQ=='))
