# SPDX-License-Identifier: MIT
from pathlib import Path
for p in (Path('/'), Path('/dev/null'), Path('bad\0path')):
    print(p.exists(), p.is_file(), p.is_dir(), p.is_symlink(),
          p.is_junction(), p.is_fifo(), p.is_socket(),
          p.is_char_device(), p.is_block_device())
print(Path("/").is_mount())
