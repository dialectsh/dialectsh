# SPDX-License-Identifier: MIT
from email.utils import formataddr, parseaddr

for text in ["a@example.org", "Ann Lee <a@example.org>", '"Lee, Ann" <a@example.org>', "a@example.org (Ann Lee)", "Ann (boss) Lee <a@example.org>",
             '"say \\"hi\\"" <a@example.org>', "<a@example.org>", "  a . b @ example.org ", "J. R. Doe <j@example.org>", "a@example.org, c@example.org",
             "A <a@example.org>, C <c@example.org>", "a@b@c", "Ann <a@example.org> x", "a@example.org (open", "alice", "", "<@h1,@h2:a@example.org>", "<@h1:a@example.org>", "<@h1", "<",
             '"quo ted"@example.org', "a@example.org <c@example.org>", "Éva <e@example.org>", "Ann\n Lee <a@example.org>", "<a@>", "a@[1.2.3.4]"]:
    print(ascii(text), ascii(parseaddr(text)))
for name in ["Ann Lee", "Lee, Ann", 'say "hi"', "J. Doe", "a\\b", "a[1]", ""]:
    text = formataddr((name, "a@example.org"))
    print(text, parseaddr(text) == (name, "a@example.org"))
