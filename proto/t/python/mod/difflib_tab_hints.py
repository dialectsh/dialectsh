# SPDX-License-Identifier: MIT
import difflib
print(list(difflib.ndiff(['\tword abc\n'], ['\tword axc\n'])))
