# SPDX-License-Identifier: MIT
import sysconfig as s
print(s.get_python_version(), s.get_config_vars("VERSION", "missing_w"))
print(s.get_default_scheme(), s.get_preferred_scheme("user"))
print(s.get_path("purelib", vars={"base":"/demo"}))
print("{" in s.get_paths(expand=[])["scripts"])
