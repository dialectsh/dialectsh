# SPDX-License-Identifier: MIT
import configparser
p = configparser.ConfigParser()
try: p.read_dict({"s":{"X":"one","x":"two"}})
except Exception as e: print(type(e).__name__)
else: print(p.get("s","x"))
