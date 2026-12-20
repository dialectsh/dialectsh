# SPDX-License-Identifier: MIT
import errno
print(errno.errorcode[errno.ENOENT], errno.EAGAIN == errno.EWOULDBLOCK, errno.ENOTDIR)
