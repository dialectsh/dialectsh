# SPDX-License-Identifier: MIT
import tempfile
with tempfile.SpooledTemporaryFile(max_size=1, mode='w+') as f:
    f.write('éé')
    f.write('!')
    f.seek(0)
    try: print(f.read())
    except UnicodeError as e: print(type(e).__name__)
