# SPDX-License-Identifier: MIT
import pydoc
import io

class Example:
    """Example text."""

print(pydoc.describe(Example), pydoc.getdoc(Example))
print(pydoc.render_doc(Example).splitlines()[0])
out = io.StringIO()
pydoc.Helper(output=out)(Example)
print(out.getvalue().splitlines()[0])
