#!/system/bin/sh
# Dell Latitude 7210 (i7-10610U) battery/AC power tuning for gbOS86.
# One-time boot tweaks + dynamic battery/AC profile & refresh-rate switching every 15s.

PIDFILE="/data/local/tmp/50-7210-power.pid"
if [ -r "$PIDFILE" ]; then
  oldpid=$(cat "$PIDFILE" 2>/dev/null || true)
  if [ -n "$oldpid" ] && kill -0 "$oldpid" 2>/dev/null; then
    kill "$oldpid" 2>/dev/null || true
    sleep 1
  fi
fi

# One-time low-risk efficiency settings
echo 0 > /proc/sys/kernel/nmi_watchdog 2>/dev/null || true
echo Y > /sys/module/snd_hda_intel/parameters/power_save_controller 2>/dev/null || true
echo auto > /sys/bus/pci/devices/0000:00:13.0/power/control 2>/dev/null || true

apply_profile() {
  _ac="$1"
  if [ "$_ac" = "1" ]; then
    _epp="balance_performance"
    _no_turbo=0
    _pl1=15000000
    _pl2=25000000
    _gpu_max=1150
    _gpu_boost=1150
    _snd_ps=0
    _aspm="default"
    _nvme_pm="on"
    _dirty=500
    _laptop=0
  else
    _epp="power"
    _no_turbo=1
    _pl1=10000000
    _pl2=15000000
    _gpu_max=700
    _gpu_boost=800
    _snd_ps=1
    _aspm="powersave"
    _nvme_pm="auto"
    _dirty=6000
    _laptop=5
  fi

  for f in /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference; do
    [ -w "$f" ] && echo "$_epp" > "$f" 2>/dev/null || true
  done
  [ -w /sys/devices/system/cpu/intel_pstate/no_turbo ] && echo "$_no_turbo" > /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null || true
  [ -w /sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw ] && echo "$_pl1" > /sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw 2>/dev/null || true
  [ -w /sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw ] && echo "$_pl2" > /sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw 2>/dev/null || true

  for f in /sys/class/drm/card*/gt_max_freq_mhz; do
    [ -w "$f" ] && echo "$_gpu_max" > "$f" 2>/dev/null || true
  done
  for f in /sys/class/drm/card*/gt_boost_freq_mhz; do
    [ -w "$f" ] && echo "$_gpu_boost" > "$f" 2>/dev/null || true
  done

  [ -w /sys/module/snd_hda_intel/parameters/power_save ] && echo "$_snd_ps" > /sys/module/snd_hda_intel/parameters/power_save 2>/dev/null || true
  [ -w /sys/module/pcie_aspm/parameters/policy ] && echo "$_aspm" > /sys/module/pcie_aspm/parameters/policy 2>/dev/null || true
  for f in /sys/bus/pci/drivers/nvme/*/power/control; do
    [ -w "$f" ] && echo "$_nvme_pm" > "$f" 2>/dev/null || true
  done

  echo "$_dirty" > /proc/sys/vm/dirty_writeback_centisecs 2>/dev/null || true
  echo "$_laptop" > /proc/sys/vm/laptop_mode 2>/dev/null || true
}

apply_display() {
  _ac="$1"
  _uid="$2"
  if [ "$_ac" = "1" ]; then
    /system/bin/settings --user "$_uid" delete system peak_refresh_rate >/dev/null 2>&1 || return 1
    /system/bin/cmd display clear-user-preferred-display-mode 0 >/dev/null 2>&1 || return 1
  else
    /system/bin/cmd display set-user-preferred-display-mode 1920 1280 48.003857 0 false >/dev/null 2>&1 || return 1
    /system/bin/settings --user "$_uid" put system peak_refresh_rate 48.1 >/dev/null 2>&1 || return 1
  fi
}

(
  last=""
  last_disp=""
  while true; do
    ac=$(cat /sys/class/power_supply/AC/online 2>/dev/null || echo 0)
    if [ "$ac" != "$last" ]; then
      apply_profile "$ac"
      last="$ac"
    fi
    if [ "$(/system/bin/getprop sys.boot_completed 2>/dev/null)" = "1" ]; then
      uid=$(/system/bin/am get-current-user 2>/dev/null)
      case "$uid" in
        ''|*[!0-9]*) ;;
        *)
          if [ "${ac}:${uid}" != "$last_disp" ]; then
            if apply_display "$ac" "$uid"; then
              last_disp="${ac}:${uid}"
            fi
          fi
          ;;
      esac
    fi
    sleep 15
  done
) </dev/null >/dev/null 2>&1 &
echo "$!" > "$PIDFILE"
