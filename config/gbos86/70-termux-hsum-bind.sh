#!/system/bin/sh
# Bind-mount HSUM User 10 Termux data dir to /data/data/com.termux
# so official native x86_64 Termux and its apt packages work on gbOS86.
SRC="/data/user/10/com.termux"
DST="/data/data/com.termux"
i=0
while [ ! -d "$SRC" ] && [ "$i" -lt 30 ]; do
  sleep 1
  i=$((i + 1))
done
[ -d "$SRC" ] || exit 0
mkdir -p "$DST"
if ! grep -q " $DST " /proc/mounts; then
  mount --bind "$SRC" "$DST"
fi
