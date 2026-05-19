self.description = "Install package with --prefix, verify prefix in DB"

import os

prefixdir = os.path.join(self.root, "prefix")

sp = pmpkg("dummy")
sp.files = ["usr/bin/dummy",
            "usr/share/man/man1/dummy.1"]
self.addpkg2db("sync", sp)

self.args = "-S dummy --prefix %s" % prefixdir

self.addrule("PACMAN_RETCODE=0")
self.addrule("PKG_EXIST=dummy")
self.addrule("PKG_PREFIX=dummy|%s" % prefixdir)
