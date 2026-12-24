# SPDX-License-Identifier: MIT
# Characters of a str by number, in short and long texts of every width, and the time that takes in long ones.
import json
import re
import time
from zlib import crc32

PARTS = "a", "ab ", "é", "a€", "\U0001f600bé", "x\ud800"
TEXTS = [(part * n)[:n] for part in PARTS for n in (0, 1, 2, 43, 63, 64, 65, 127, 128, 129, 130, 192, 193, 500)]


def places(n):
    return sorted({-n - 1, -n, -65, -64, -1, 0, 1, 2, 63, 64, 65, 127, 128, 129, n - 64, n - 1, n, n + 1})


for text in TEXTS:
    n = len(text)
    seen = []
    # two texts in turn, as in a comparison
    other = text + "é"
    for i in places(n):
        try:
            seen.append(text[i] + other[i])
        except IndexError as e:
            seen.append(str(e))
        for j in places(n):
            piece = text[i:j]
            seen += piece, text[i:j:-1], text[i:j:3], other[j:i:-2], len(piece)
            seen += text.find("b", i, j), text.rfind("b", i, j), text.find("é", i), text.rfind("", i, j)
            seen += text.startswith(piece, i), text.endswith(piece, i, j), text.startswith(("b", "x"), i, j)
            seen += text.startswith("", i, j), text.count("b", i, j)
        if 0 <= i:
            m = re.compile("b|é").search(text, i)
            seen.append(m and m.span())
    if "\ud800" not in text:
        seen.append(json.JSONDecoder().raw_decode(text + '["é", 1] x', n))
    print(n, crc32(ascii(seen).encode()))

print("abc"[True], "héllo"[-4], ("é" * 300)[2**70:] == "", ("é" * 300 + "z")[:-2**70:-1][:2])
try:
    ("a" * 300)[2**70]
except IndexError as e:
    print(type(e).__name__)


def walk(text):
    i = 0
    while i < len(text):
        text[i]
        i += 1


def windows(text):
    for i in range(len(text)):
        text[i:i + 3]


def find(text):
    i = 0
    while (i := text.find("b", i) + 1) and text.startswith("b", i - 1):
        pass


def tokens(text):
    pattern, i = re.compile(r"\w"), 0
    while m := pattern.match(text, i):
        i = m.end()


def growth(job, part):
    """How many times longer one step takes in a text eight times as long."""
    times = []
    for size in 2000, 16000:
        text = part * (size // len(part))
        start = time.process_time()
        job(text)
        times.append(time.process_time() - start)
    return times[1] / max(times[0], 1e-6) / 8


for job in walk, windows, find, tokens:
    for part in "ab", "éb":
        print(job.__name__, ascii(part), any(growth(job, part) < 3 for _ in range(3)) or "slower in a longer text")


def twins(n):
    """The time of 2,000 steps through the start of two equal texts of n characters that are not one string."""
    one, other = "éb" * (n // 2), "".join(["éb" * (n // 2 - 1), "éb"])
    one[0] == other[0]
    start = time.process_time()
    for i in range(2000):
        one[i] == other[i]
    return time.process_time() - start


print("twins", any(twins(2_000_000) < 20 * twins(20_000) for _ in range(3)) or "slower in longer texts")
