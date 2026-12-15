-- SPDX-License-Identifier: MIT
-- block languages of dsh, in the order they are tried; each is a module here with a `block` table (spec/10-dsh.md). MIT
-- cli and sel are soft (spec/16 L7): their block tables say soft = true, and a script may declare the name.
return {"run", "sql", "sh", "re", "awk", "json", "make", "jq", "cli", "sel"}
