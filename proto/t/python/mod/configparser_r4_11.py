# SPDX-License-Identifier: MIT
import configparser
p = configparser.ConfigParser()
p["s"] = {"old":"1"}
p["s"] = {"new":"2"}
print(p.has_option("s","old"))
