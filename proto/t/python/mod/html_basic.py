# SPDX-License-Identifier: MIT
import html
print(html.escape('<"&\'>'), html.escape('"&', []))
print(html.unescape('&lt;&#x1F600;&#169;&amp;lt;&bogus;'))
