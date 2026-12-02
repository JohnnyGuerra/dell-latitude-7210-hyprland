#!/system/bin/sh
# Enable 6 GiB LZ4 zram swap on Dell Latitude 7210 (16 GB RAM).
ZDEV=/dev/block/zram0
[ -b "$ZDEV" ] || ZDEV=/dev/zram0
[ -b "$ZDEV" ] || exit 0
grep -q "zram0" /proc/swaps 2>/dev/null && exit 0
echo 1 > /sys/block/zram0/reset 2>/dev/null || true
echo lz4 > /sys/block/zram0/comp_algorithm 2>/dev/null || true
echo 6442450944 > /sys/block/zram0/disksize
/system/bin/mkswap "$ZDEV" >/dev/null
/system/bin/swapon -p 100 "$ZDEV"
echo 60 > /proc/sys/vm/swappiness 2>/dev/null || true
echo 0 > /proc/sys/vm/page-cluster 2>/dev/null || true
