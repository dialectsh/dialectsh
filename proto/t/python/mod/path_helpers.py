# SPDX-License-Identifier: MIT
import genericpath, platform
from urllib.request import pathname2url
print(genericpath.commonprefix(['foo', 'foe']), platform.win32_is_iot())
print(pathname2url('/a b'))
