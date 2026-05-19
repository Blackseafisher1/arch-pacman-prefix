#!/bin/bash
# Test --prefix feature: install, verify DB, verify files, remove
set -e

PACMAN=./build/pacman
TMPDIR=$(mktemp -d /tmp/pactest-XXXXX)
ROOT=$TMPDIR/root
PREFIX=$TMPDIR/prefix
DBPATH=$ROOT/var/lib/pacman
CACHEDIR=$ROOT/var/cache/pacman/pkg
HOOKDIR=$ROOT/usr/share/libalpm/hooks
PKGNAME="dummy-1.0-1"

cleanup() { rm -rf "$TMPDIR"; }
trap cleanup EXIT

# Setup minimal root
mkdir -p "$ROOT/bin" "$DBPATH/local" "$CACHEDIR" "$HOOKDIR" "$PREFIX"
cp /bin/sh "$ROOT/bin/sh"

# Create package
mkdir -p "$CACHEDIR"
cat > /tmp/pkgbuild.py << 'EOF'
import sys, os
sys.path.insert(0, 'test/pacman')
from pmpkg import pmpkg

p = pmpkg("dummy")
p.files = ["usr/bin/dummy", "usr/share/man/man1/dummy.1"]
p.makepkg("/tmp")
print(p.filename())
EOF
PKG=$(python3 /tmp/pkgbuild.py)
cp /tmp/$PKG $CACHEDIR/

# Generate sync db
python3 -c "
import sys
sys.path.insert(0, 'test/pacman')
from pmdb import pmdb
from pmpkg import pmpkg

p = pmpkg('dummy')
p.files = ['usr/bin/dummy', 'usr/share/man/man1/dummy.1']
p.desc = 'Test package'

db = pmdb('sync', '$ROOT')
db.pkgs = [p]
db.generate()
"

# Create minimal pacman.conf
cat > "$ROOT/etc/pacman.conf" << EOF
[options]
RootDir = $ROOT
DBPath = $DBPATH
CacheDir = $CACHEDIR
HookDir = $HOOKDIR

[testing]
Server = file://$ROOT/var/lib/pacman/sync
Include = /dev/null

[core]
Server = file://$ROOT/var/lib/pacman/sync
Include = /dev/null

[extra]
Server = file://$ROOT/var/lib/pacman/sync
Include = /dev/null
EOF

echo "=== TEST 1: Install with --prefix ==="
$PACMAN --noconfirm --config "$ROOT/etc/pacman.conf" \
        --root "$ROOT" --dbpath "$DBPATH" \
        --cachedir "$CACHEDIR" --hookdir "$HOOKDIR" \
        -Sy dummy --prefix "$PREFIX" 2>&1 | tail -5

echo "Return code: $?"
[ $? -eq 0 ] && echo "PASS: Install succeeded" || echo "FAIL: Install failed"

echo ""
echo "=== TEST 2: Verify %PREFIX% in local DB ==="
DESC="$DBPATH/local/$PKGNAME/desc"
if [ -f "$DESC" ]; then
    PREFIX_VAL=$(grep -A1 "%PREFIX%" "$DESC" | tail -1)
    echo "Prefix in DB: $PREFIX_VAL"
    [ "$PREFIX_VAL" = "$PREFIX" ] && echo "PASS: DB prefix correct" || echo "FAIL: wrong prefix"
else
    echo "FAIL: DB entry not found"
fi

echo ""
echo "=== TEST 3: Verify files at prefix location ==="
if [ -f "$PREFIX/usr/bin/dummy" ]; then
    echo "PASS: binary exists at prefix"
else
    echo "FAIL: binary not at prefix"
fi
if [ -f "$PREFIX/usr/share/man/man1/dummy.1" ]; then
    echo "PASS: man page exists at prefix"
else
    echo "FAIL: man page not at prefix"
fi

echo ""
echo "=== TEST 4: Remove package ==="
$PACMAN --noconfirm --config "$ROOT/etc/pacman.conf" \
        --root "$ROOT" --dbpath "$DBPATH" \
        --cachedir "$CACHEDIR" --hookdir "$HOOKDIR" \
        -R dummy 2>&1 | tail -5
[ $? -eq 0 ] && echo "PASS: Remove succeeded" || echo "FAIL: Remove failed"

echo ""
echo "=== TEST 5: Verify files removed from prefix ==="
if [ ! -f "$PREFIX/usr/bin/dummy" ]; then
    echo "PASS: binary removed from prefix"
else
    echo "FAIL: binary still at prefix"
fi

echo ""
echo "=== TEST 6: Install WITHOUT prefix (default behavior) ==="
$PACMAN --noconfirm --config "$ROOT/etc/pacman.conf" \
        --root "$ROOT" --dbpath "$DBPATH" \
        --cachedir "$CACHEDIR" --hookdir "$HOOKDIR" \
        -Sy dummy 2>&1 | tail -5
[ $? -eq 0 ] && echo "PASS: Default install succeeded" || echo "FAIL: Default install failed"

DESC="$DBPATH/local/$PKGNAME/desc"
if grep -q "%PREFIX%" "$DESC"; then
    echo "FAIL: DB has %PREFIX% for non-prefixed pkg"
else
    echo "PASS: DB has no %PREFIX% for default install"
fi

if [ -f "$ROOT/usr/bin/dummy" ]; then
    echo "PASS: binary at root location"
else
    echo "FAIL: binary not at root"
fi

echo ""
echo "All tests complete"
