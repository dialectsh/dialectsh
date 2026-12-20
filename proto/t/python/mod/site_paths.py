# SPDX-License-Identifier: MIT
import site,sys
print(site.getuserbase() == site.USER_BASE, site.getusersitepackages() == site.USER_SITE)
print(any(x.endswith("site-packages") for x in site.getsitepackages()))
site.addsitedir("/example/w-site")
site.addsitedir("/example/w-site")
print(sys.path.count("/example/w-site"))
