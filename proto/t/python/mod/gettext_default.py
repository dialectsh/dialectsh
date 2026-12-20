# SPDX-License-Identifier: MIT
from gettext import gettext, ngettext
print(gettext("hello"), [ngettext("item", "items", i) for i in range(3)])
