#!/system/bin/sh
# Dell Latitude 7210 (i7-10610U) battery/AC power tuning for gbOS86.
# Applies PCIe ASPM powersave once, then adjusts CPU EPP and Intel RAPL PL1/PL2 on AC changes.
echo powersave > /sys/module/pcie_aspm/parameters/policy 2>/dev/null || true

apply_profile() {
  _ac="$1"
  if [ "$_ac" = "1" ]; then
    _epp="balance_performance"
    _pl1=15000000
    _pl2=25000000
  else
    _epp="balance_power"
    _pl1=12000000
    _pl2=18000000
  fi
  for f in /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference; do
    [ -w "$f" ] && echo "$_epp" > "$f" 2>/dev/null || true
  done
  [ -w /sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw ] && echo "$_pl1" > /sys/class/powercap/intel-rapl:0/constraint_0_power_limit_uw 2>/dev/null || true
  [ -w /sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw ] && echo "$_pl2" > /sys/class/powercap/intel-rapl:0/constraint_1_power_limit_uw 2>/dev/null || true
}

(
  last=""
  while true; do
    ac=$(cat /sys/class/power_supply/AC/online 2>/dev/null || echo 0)
    if [ "$ac" != "$last" ]; then
      apply_profile "$ac"
      last="$ac"
    fi
    sleep 15
  done
) >/dev/null 2>&1 &
