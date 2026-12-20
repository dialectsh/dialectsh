# SPDX-License-Identifier: MIT
import configparser as cp
p = cp.ConfigParser(interpolation=cp.ExtendedInterpolation())
p.read_string("[a]\nx=${b:y}\n[b]\ny=prod")
print(p.get("a", "x", vars={"y":"dev"}))
