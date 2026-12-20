# SPDX-License-Identifier: MIT
import tempfile, shutil
print(tempfile._infer_return_type(b'', None) is bytes)
print(len(next(tempfile._RandomNameSequence())), tempfile.gettempprefixb())
print(tempfile._text_openflags == tempfile._bin_openflags, shutil.rmtree.avoids_symlink_attacks)
