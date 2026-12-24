# SPDX-License-Identifier: MIT
# A tar header whose numbers are none is refused, also in fields that its kind of member does not use, and an extended
# header must be followed by the one it is about.
import io
import tarfile


def archive(format, names):
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode="w", format=format) as t:
        for name in names:
            info = tarfile.TarInfo(name)
            info.size = 700
            t.addfile(info, io.BytesIO(b"x" * 700))
    return bytearray(out.getvalue())


def sealed(data, at):
    data[at + 148:at + 156] = b" " * 8
    data[at + 148:at + 156] = b"%06o\0 " % sum(data[at:at + 512])
    return bytes(data)


def names(data, **options):
    try:
        with tarfile.open(fileobj=io.BytesIO(data), **options) as t:
            return [(m.name[:9], len(m.name), m.size, sorted(m.pax_headers)) for m in t]
    except tarfile.ReadError as e:
        return "ReadError " + str(e).split("\n")[0]


FIELDS = {"mode": 100, "uid": 108, "gid": 116, "size": 124, "mtime": 136, "devmajor": 329, "devminor": 337}
for kind, format, files in (("file", tarfile.USTAR_FORMAT, ["a", "b"]), ("pax", tarfile.PAX_FORMAT, ["\xe9" * 90, "b"]),
                            ("gnu", tarfile.GNU_FORMAT, ["n" * 150, "b"])):
    print(kind, names(archive(format, files)))
    for field, at in FIELDS.items():
        for value in b"9", b"x1", b"1 2":
            data = archive(format, files)
            data[at:at + 8] = value.ljust(8, b"\0")
            data = sealed(data, 0)
            print(kind, field, value, names(data), names(data, ignore_zeros=kind == "file"))

# An extended header, then nothing, zeros, or a header with a wrong checksum.
long = bytes(archive(tarfile.GNU_FORMAT, ["n" * 150, "b"]))
broken = bytearray(long)
broken[1024] ^= 1
for data in long[:1024], long[:1024] + bytes(1024), bytes(broken):
    print(names(data), names(data, ignore_zeros=True))

# The data is there but not the rest of its block.
plain = bytes(archive(tarfile.USTAR_FORMAT, ["a", "b"]))
for size in 1100, 1212, 1535, 1536, 2748, 3071, 3072:
    print(size, names(plain[:size]))

# A sign, underscores and blanks around a number are taken, also where the field is not used.
for value in b"-1", b"1_0", b" 12 ", b"+7", b"0o17", b"1__0", b"_1", b"--1":
    for field in "uid", "devminor":
        data = archive(tarfile.USTAR_FORMAT, ["a"])
        data[FIELDS[field]:FIELDS[field] + 8] = value.ljust(8, b"\0")
        try:
            print(field, value, [m.uid for m in tarfile.open(fileobj=io.BytesIO(sealed(data, 0)))])
        except tarfile.ReadError:
            print(field, value, "ReadError")

# Zero bytes after the records of a pax header.
data = bytearray(archive(tarfile.PAX_FORMAT, ["\xe9" * 60]))
print(names(data))
size = int(bytes(data[124:135]), 8)
for more in 1, 3, 512 - size:
    data[124:135] = b"%011o" % (size + more)
    print(names(sealed(data, 0)))

# An archive that ends after an extended header, a global one too.
out = io.BytesIO()
with tarfile.open(fileobj=out, mode="w", format=tarfile.PAX_FORMAT, pax_headers={"comment": "0123"}) as t:
    t.addfile(tarfile.TarInfo("a"))
first = archive(tarfile.USTAR_FORMAT, ["b"])[:512]
for name, data in ("global", out.getvalue()[:1536]), ("after a member", first + out.getvalue()[:1536]):
    for size in len(data), len(data) - 212, len(data) - 512, len(data) - 700:
        for mode in "r:", "r|":
            try:
                with tarfile.open(fileobj=io.BytesIO(data[:size]), mode=mode) as t:
                    print(name, size, [m.name for m in t])
            except tarfile.ReadError as e:
                print(name, size, e)

# Bytes in a pax record that are no UTF-8.
out = io.BytesIO()
with tarfile.open(fileobj=out, mode="w", format=tarfile.PAX_FORMAT) as t:
    info = tarfile.TarInfo("a")
    info.pax_headers = {"comment": "\xe9\xe9"}
    t.addfile(info)
data = out.getvalue().replace(b"\xc3\xa9\xc3\xa9", b"\xc3\xa9\xc3x")
print([ascii(m.pax_headers) for m in tarfile.open(fileobj=io.BytesIO(data))])
