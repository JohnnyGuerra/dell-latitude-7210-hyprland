#!/system/bin/sh
# Automatically enable on-screen keyboard when Dell Latitude 7210 Alps folio (044e) is detached.
(
  while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ]; do sleep 2; done
  last=""
  while true; do
    if grep -qs "^044e$" /sys/bus/usb/devices/*/idVendor 2>/dev/null; then
      want="0"
    else
      want="1"
    fi
    if [ "$want" != "$last" ]; then
      /system/bin/settings --user current put secure show_ime_with_hard_keyboard "$want" 2>/dev/null || true
      last="$want"
    fi
    sleep 3
  done
) >/dev/null 2>&1 &
