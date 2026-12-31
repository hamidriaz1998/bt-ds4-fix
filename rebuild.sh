#!/usr/bin/env bash
# Rebuild and install the patched bluetooth.ko (DS4 reconnect fix) for the
# running kernel. See README.md. Usage: ./rebuild.sh [--no-install] [--version X.Y.Z] [--kernel KREL]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH="$HERE/ds4.patch"
KREL="$(uname -r)"
INSTALL=1
V=""

while [ $# -gt 0 ]; do
  case "$1" in
    --no-install) INSTALL=0 ;;
    --version) V="$2"; shift ;;
    --kernel) KREL="$2"; shift ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
  shift
done

# 7.2.15-1-omarchy -> 7.2.15 ; 7.3.0-1-omarchy -> 7.3 (upstream tags drop .0)
if [ -z "$V" ]; then
  V="${KREL%%-*}"
  V="${V%.0}"
fi
TAG="v$V"

BUILD="/usr/lib/modules/$KREL/build"
[ -d "$BUILD" ] || { echo "No headers at $BUILD (install the kernel headers matching $KREL)" >&2; exit 1; }
[ -f "$PATCH" ] || { echo "Missing $PATCH" >&2; exit 1; }

WORK="$HERE/build-$V"
SRC="$WORK/net/bluetooth"
rm -rf "$WORK"
mkdir -p "$SRC"
cd "$SRC"

echo "==> Fetching net/bluetooth at $TAG"
curl -sfL "https://api.github.com/repos/gregkh/linux/contents/net/bluetooth?ref=$TAG" -o list.json \
  || { echo "Tag $TAG not found upstream (try --version)" >&2; exit 1; }
python3 -I -c "
import json
d=json.load(open('list.json'))
open('files.txt','w').write('\n'.join(x['name'] for x in d if x['type']=='file'))"
xargs -P8 -I{} curl -sfL "https://raw.githubusercontent.com/gregkh/linux/$TAG/net/bluetooth/{}" -o {} < files.txt

echo "==> Applying $PATCH"
if ! patch -p0 --forward l2cap_core.c < "$PATCH"; then
  echo "Patch failed to apply cleanly to $TAG." >&2
  echo "Redo the two edits by hand (see README.md), then build manually." >&2
  find . -name '*.rej' -o -name '*.orig' | sed 's/^/  leftover: /' >&2
  exit 1
fi
grep -q 'DualShock 4 clones' l2cap_core.c || { echo "Patch marker missing after apply" >&2; exit 1; }

echo "==> Building for $KREL"
make -C "$BUILD" M="$WORK/net/bluetooth" CONFIG_BT=m \
  CONFIG_BT_RFCOMM= CONFIG_BT_BNEP= CONFIG_BT_HIDP= CONFIG_BT_6LOWPAN= modules 2>&1 | tail -5
KO="$SRC/bluetooth.ko"
[ -f "$KO" ] || { echo "Build failed: no bluetooth.ko" >&2; exit 1; }
strip --strip-debug "$KO"

VM_BUILT="$(modinfo -F vermagic "$KO")"
echo "Built module vermagic: $VM_BUILT"
case "$VM_BUILT" in
  "$KREL "*) ;;
  *) echo "vermagic does not match $KREL, refusing to install" >&2; exit 1 ;;
esac

if [ "$INSTALL" -eq 0 ]; then
  echo "==> --no-install: module at $KO"
  exit 0
fi

echo "==> Installing"
DEST="/usr/lib/modules/$KREL/updates"
pkexec sh -c "mkdir -p '$DEST' && cp '$KO' '$DEST/bluetooth.ko' && depmod '$KREL'"
echo "installed srcversion: $(modinfo -F srcversion "$DEST/bluetooth.ko")"
echo "==> Done. Reboot to load it, then check:"
echo "    cat /sys/module/bluetooth/srcversion   # should match the line above"
