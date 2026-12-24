# SPDX-License-Identifier: MIT
# What a header holds comes back whole, and a malformed header gives no cookie.
from http.cookies import CookieError, Morsel, SimpleCookie

for value in ['plain', '', 'a b', 'say "hi" now', 'a;b,c', 'back\\slash', '"', 'x\\"y', 'a=b=c', 'é(1)', 'a[1]{}']:
    jar = SimpleCookie()
    jar["k"] = value
    text = jar.output(header="").strip()
    again = SimpleCookie(text)
    print(ascii(text), again["k"].value == value)
for text in ['a=1; b="x\\"y; z"; c=3', 'a="x\\073y"; b=2', 'a=1; expires=Wed, 01 Jan 2020 00:00:00 GMT; Path=/x; secure; b=2',
             '$Version=1; a=1; $Path=/p', 'a', 'a=1; b', 'a b=2', 'path=/x; a=1', 'a=1; path', '"a"=1', 'a=1;;b=2',
             'a = 1 ;b= "2 3"', 'a="open; b=2', 'a=1 b=2', 'a=[1]', '  a=1  ', 'a=1, b=2', '']:
    jar = SimpleCookie()
    try:
        jar.load(text)
        print(ascii(text), sorted((k, m.value, m.coded_value, m["path"], m["expires"], m["secure"]) for k, m in jar.items()))
    except CookieError as err:
        print(ascii(text), type(err).__name__)
for action in (lambda: SimpleCookie().__setitem__("a b", "1"), lambda: SimpleCookie().__setitem__("a", "1\r\nX: 2"),
               lambda: Morsel().__setitem__("path", "/\r\nSet-Cookie: b=2"), lambda: SimpleCookie().__setitem__("(a)", "1")):
    try:
        action()
        print("accepted")
    except CookieError:
        print("CookieError")
