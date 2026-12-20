# SPDX-License-Identifier: MIT
import tarfile, tempfile, io, os
buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode="w") as t:
    for name in ("skip", "save"):
        x = tarfile.TarInfo(name)
        x.mode, x.mtime = 0o667, 1234567890
        t.addfile(x)
buf.seek(0)
def choose(member, dest):
    if member.name == "save":
        return tarfile.data_filter(member.replace(name="copy"), dest)
with tempfile.TemporaryDirectory() as d, tarfile.open(fileobj=buf) as t:
    t.extractall(d, filter=choose)
    st = os.stat(os.path.join(d, "copy"))
    print(os.listdir(d), oct(st.st_mode & 0o777), int(st.st_mtime))
    try:
        tarfile.data_filter(tarfile.TarInfo("../outside"), d)
    except tarfile.OutsideDestinationError as exc:
        print(exc.tarinfo.name)
