# SPDX-License-Identifier: MIT
import glob
from os.path import normcase
print(normcase("AZ"))
print(glob.translate("**/a?.*", recursive=True))
print(glob.translate("*.txt", include_hidden=True))
print(glob.glob("", dir_fd=None))
