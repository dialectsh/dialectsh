# SPDX-License-Identifier: MIT
import logging

record = logging.LogRecord("app", logging.WARNING, "p", 1, "got $%s {x}", ("5",), None)
for style, fmt in [("$", "$levelname:${message}!"), ("$", "$$ $message $$"), ("$", None), ("$", "no field"), ("$", "$message costs $"), ("$", "$nofield"),
                   ("{", "{levelname:>9}|{message}|"), ("{", "none"), ("{", "{nofield}"), ("%", "%(name)s %(message)s %%"), ("%", "%(nofield)s"), ("%", "none"), ("?", "x")]:
    try:
        print(style, fmt, logging.Formatter(fmt, style=style).format(record))
    except (ValueError, KeyError) as err:
        print(style, fmt, type(err).__name__, err)
print(logging.Formatter("$message $where", style="$", defaults={"where": "here"}).format(record))
