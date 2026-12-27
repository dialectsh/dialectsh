# SPDX-License-Identifier: MIT
import inspect
import io
import mimetypes
import os
import pathlib
import tempfile


def attempt(call, *args, **named):
    try:
        return call(*args, **named)
    except Exception as error:
        return type(error).__name__ + ": " + str(error)


# the machine's own files stay out of the answers
mimetypes.knownfiles[:] = []
for name in ("a.tar.gz a.tgz a.TGZ a.gz a.GZ a.Z a.z a.tar.Z a.tbz2 a.svgz a.svg.gz a.txz a.tz a.taz a.html.br a.xz A.PY a.py a.md"
             " a .py .bashrc a. d.py/file ... ..py a.unknown x.html?y x#y.html //h/x.png c:/x.html http://h/x.html?q=a.png#f.js"
             " http://h.com http://h/a.tar.gz http://h/x.tar.gz;type=a file:///x/y.pdf mailto:x.html data:text/html,abc data:,x"
             " data:image/png;base64,xx data:;charset=u,x data:foo data:foo,x data:a=b,x DATA:text/css,x x.gz.gz x.rtf x.jpg"
             " x.xul x.mid x.pict").split() + ["", "a b.txt", "\xe9.txt", b"x.txt", pathlib.Path("q/x.tar.gz"), 3, None]:
    print(name, attempt(mimetypes.guess_type, name), attempt(mimetypes.guess_type, name, False),
          attempt(mimetypes.guess_file_type, name), attempt(mimetypes.guess_file_type, name, strict=False))
for kind in ["text/html", "TEXT/HTML", "image/jpg", "image/jpeg", "foo/bar", "audio/midi", "", "text/html; charset=utf-8", 3]:
    print(kind, attempt(mimetypes.guess_extension, kind), attempt(mimetypes.guess_extension, kind, strict=False),
          attempt(mimetypes.guess_all_extensions, kind), attempt(mimetypes.guess_all_extensions, kind, False))

mimetypes.add_type("text/x-foo", ".foo")
mimetypes.add_type("text/html", ".foo")
mimetypes.add_type("x/y", ".bar", strict=False)
print(mimetypes.guess_type("a.foo"), mimetypes.guess_all_extensions("text/x-foo"), mimetypes.guess_all_extensions("text/html"))
print(mimetypes.guess_type("a.bar"), mimetypes.guess_type("a.bar", strict=False), mimetypes.common_types[".bar"])
mimetypes.types_map[".k"] = "k/k"
mimetypes.encodings_map[".e"] = "enc"
mimetypes.suffix_map[".ke"] = ".k.e"
print(mimetypes.guess_type("a.k"), mimetypes.guess_type("a.ke"), mimetypes.guess_all_extensions("k/k"))

with tempfile.TemporaryDirectory() as folder:
    path = os.path.join(folder, "mime.types")
    with open(path, "w") as out:
        out.write("# note\ntext/one one uno # dos\n\ntext/two\n#text/four four\ntext/html one2 html\n")
    found = mimetypes.read_mime_types(path)
    print(found[".uno"], found[".one2"], found[".py"], ".dos" in found, ".four" in found, mimetypes.read_mime_types(path + "x"))
    base = mimetypes.MimeTypes((path,))
    print(base.guess_type("a.uno"), base.guess_type("a.foo"), base.guess_all_extensions("text/html"), len(base.types_map),
          base.types_map_inv[1]["text/one"], ".ke" in base.suffix_map)
    base.add_type("a/b", ".uno")
    print(base.guess_type("a.uno"), mimetypes.guess_type("a.uno"), base.guess_extension("a/b"))
    base.readfp(io.StringIO("i/o inout\n"), strict=False)
    print(base.guess_type("a.inout"), base.guess_type("a.inout", strict=False))
    print(attempt(base.read, path + "x").split(":")[0])
    mimetypes.init([path])
    print(mimetypes.guess_type("a.uno"), mimetypes.guess_type("a.foo"), mimetypes.types_map[".uno"])
    mimetypes.knownfiles.append(path)
    mimetypes.init()
    print(mimetypes.inited, mimetypes.guess_type("a.one"), mimetypes.guess_type("a.foo"), mimetypes.guess_type("a.k"))


class Shout(mimetypes.MimeTypes):
    def add_type(self, kind, ext, strict=True):
        super().add_type(kind.upper(), ext, strict)


print(Shout().guess_type("a.py"), Shout().guess_type("a.tgz"))
print(attempt(mimetypes.guess_type), attempt(mimetypes.guess_type, "a", x=1), attempt(mimetypes.guess_file_type, "a", True),
      attempt(mimetypes.add_type, "a"), sep="\n")
print(*[inspect.signature(call) for call in (
    mimetypes.guess_type, mimetypes.guess_file_type, mimetypes.guess_extension, mimetypes.add_type, mimetypes.init,
    mimetypes.read_mime_types, mimetypes.MimeTypes, mimetypes.MimeTypes.guess_type)])
