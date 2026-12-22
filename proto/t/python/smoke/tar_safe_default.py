# SPDX-License-Identifier: MIT
# Without a filter, tarfile and shutil extract with the data filter, as Python 3.14 does, and give no warning.
# CPython 3.13 trusts the archive there, so the differential runner cannot compare this file.
import io, os, shutil, sys, tarfile, tempfile, warnings
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "mod"))
from tar_hostile_filters import COUNT, archive, attempt

warnings.simplefilter("error")


def everything(data, dest):
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        tar.extractall(dest)


def lenient(data, dest):
    with tarfile.open(fileobj=io.BytesIO(data), errorlevel=0) as tar:
        tar.extractall(dest)


def explicit(data, dest):
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        tar.extractall(dest, filter="data")


def one_by_one(data, dest):
    first = None
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        for member in tar.getmembers():
            try:
                tar.extract(member, dest)
            except (tarfile.TarError, OSError, KeyError) as exc:
                first = first or exc
    if first:
        raise first


def unpack(data, dest):
    with tempfile.NamedTemporaryFile(suffix=".tar") as f:
        f.write(data)
        f.flush()
        shutil.unpack_archive(f.name, dest)


for index in range(COUNT):
    results = [attempt(index, how) for how in (everything, one_by_one, unpack, lenient)]
    print(results[0][0], results[0][1], *[r[2] for r in results], results[0] == attempt(index, explicit), sep=", ")

# Ordinary content, links inside the destination included, comes out; ownership and odd modes do not.
with tempfile.TemporaryDirectory() as dest:
    everything(archive([("d", "dir", ""), ("d/f", "file", b"text"), ("d/s", "sym", "f"), ("d/h", "hard", "d/f")]), dest)
    print(sorted(os.listdir(dest + "/d")), os.readlink(dest + "/d/s"), open(dest + "/d/h").read())

# A hard link to its own name leaves the file; CPython removes it first and then has nothing to link.
with tempfile.TemporaryDirectory() as dest:
    with open(dest + "/keep", "w") as f:
        f.write("kept")
    everything(archive([("keep", "hard", "keep")]), dest)
    print(os.listdir(dest), open(dest + "/keep").read())
print(tarfile.TarFile.extraction_filter)
# The old default is one assignment away.
tarfile.TarFile.extraction_filter = staticmethod(tarfile.fully_trusted_filter)
print(attempt(0, everything), attempt(0, unpack))
