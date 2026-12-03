#!/system/bin/sh
# Dell Latitude 7210 folio detach/attach handler for gbOS86.
# Detached (USB 044e absent): hides serio0 atkbd from Android EventHub so Gboard exits
# physical-keyboard mode, while keeping atkbd bound and bridging side hardware volume buttons
# through /dev/atkbd-vol -> /dev/uinput ("Latitude 7210 Volume Buttons").
# Attached (USB 044e present): stops volume bridge, restores canonical serio0 /dev/input/eventN,
# and sets show_ime_with_hard_keyboard=0.

PIDFILE="/data/local/tmp/60-folio-ime.pid"
BRIDGE_PIDFILE="/data/local/tmp/7210-vol-bridge.pid"
BRIDGE_BIN="/data/adb/bin/7210-vol-bridge"
SERIO="/sys/bus/serio/devices/serio0"
RAW_NODE="/dev/atkbd-vol"

stop_pidfile() {
  _pf="$1"
  if [ -r "$_pf" ]; then
    _p=$(cat "$_pf" 2>/dev/null || true)
    if [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null; then
      kill "$_p" 2>/dev/null || true
      sleep 1
    fi
    rm -f "$_pf"
  fi
}

stop_pidfile "$PIDFILE"
stop_pidfile "$BRIDGE_PIDFILE"

serio_evname() {
  for _e in "$SERIO"/input/input*/event*; do
    [ -e "$_e" ] && { basename "$_e"; return 0; }
  done
  return 1
}

bind_atkbd() {
  [ -e "$SERIO/drvctl" ] || return 1
  if [ ! -e "$SERIO/driver" ]; then
    printf 'atkbd' > "$SERIO/drvctl" 2>/dev/null || return 1
    printf 'auto' > "$SERIO/bind_mode" 2>/dev/null || true
    return 0
  fi
  printf 'auto' > "$SERIO/bind_mode" 2>/dev/null || true
  return 0
}

rebind_atkbd() {
  [ -e "$SERIO/drvctl" ] || return 1
  if [ -e "$SERIO/driver" ]; then
    printf 'manual' > "$SERIO/bind_mode" 2>/dev/null || true
    printf 'none' > "$SERIO/drvctl" 2>/dev/null || return 1
    sleep 1
  fi
  printf 'atkbd' > "$SERIO/drvctl" 2>/dev/null || return 1
  printf 'auto' > "$SERIO/bind_mode" 2>/dev/null || true
  return 0
}

enter_tablet_mode() {
  _fresh=0
  if [ ! -e "$SERIO/driver" ]; then
    bind_atkbd || return 1
    _fresh=1
  fi

  _ev=""
  _i=0
  while [ "$_i" -lt 3 ]; do
    _ev=$(serio_evname) && break
    sleep 1
    _i=$((_i + 1))
  done
  [ -n "$_ev" ] || return 1

  # If we just bound atkbd, wait briefly for ueventd to create /dev/input/$_ev before removing it.
  if [ "$_fresh" = "1" ]; then
    _i=0
    while [ "$_i" -lt 3 ] && [ ! -e "/dev/input/$_ev" ]; do
      sleep 1
      _i=$((_i + 1))
    done
  fi

  _dev=$(cat "/sys/class/input/$_ev/dev" 2>/dev/null)
  [ -n "$_dev" ] || return 1
  _maj=${_dev%:*}
  _min=${_dev#*:}

  stop_pidfile "$BRIDGE_PIDFILE"
  rm -f "$RAW_NODE"
  /system/bin/mknod "$RAW_NODE" c "$_maj" "$_min" 2>/dev/null || return 1
  chmod 600 "$RAW_NODE" 2>/dev/null || true
  rm -f "/dev/input/$_ev" 2>/dev/null || true

  if [ -x "$BRIDGE_BIN" ]; then
    "$BRIDGE_BIN" "$RAW_NODE" </dev/null >/dev/null 2>&1 &
    echo "$!" > "$BRIDGE_PIDFILE"
  fi
  return 0
}

enter_folio_mode() {
  stop_pidfile "$BRIDGE_PIDFILE"
  rm -f "$RAW_NODE"
  _ev=$(serio_evname || true)
  if [ ! -e "$SERIO/driver" ] || [ -z "$_ev" ] || [ ! -e "/dev/input/$_ev" ]; then
    rebind_atkbd || return 1
  fi
  return 0
}

bridge_alive() {
  [ -r "$BRIDGE_PIDFILE" ] || return 1
  _p=$(cat "$BRIDGE_PIDFILE" 2>/dev/null || true)
  [ -n "$_p" ] && kill -0 "$_p" 2>/dev/null
}

(
  last_mode=""
  last_ime=""
  while true; do
    if grep -qs "^044e$" /sys/bus/usb/devices/*/idVendor 2>/dev/null; then
      want="0"
    else
      want="1"
    fi

    if [ "$want" != "$last_mode" ]; then
      if [ "$want" = "1" ]; then
        enter_tablet_mode && last_mode="$want"
      else
        enter_folio_mode && last_mode="$want"
      fi
    elif [ "$want" = "1" ] && ! bridge_alive; then
      enter_tablet_mode || true
    fi

    if [ "$(/system/bin/getprop sys.boot_completed 2>/dev/null)" = "1" ]; then
      uid=$(/system/bin/am get-current-user 2>/dev/null)
      case "$uid" in
        ''|*[!0-9]*) ;;
        *)
          if [ "${want}:${uid}" != "$last_ime" ]; then
            if /system/bin/settings --user "$uid" put secure show_ime_with_hard_keyboard "$want" >/dev/null 2>&1; then
              last_ime="${want}:${uid}"
            fi
          fi
          ;;
      esac
    fi
    sleep 2
  done
) </dev/null >/dev/null 2>&1 &
echo "$!" > "$PIDFILE"
