#!/system/bin/sh
# Keep Tailscale CGNAT (100.64.0.0/10) routable for UID 0-2000 (root sshd, shell adbd)
# when Tailscale VPN runs under HSUM User 10.
(
  while true; do
    if ip link show tun0 >/dev/null 2>&1; then
      TBL=$(ip rule show | awk '/lookup tun0/{print "tun0"; exit}')
      [ -n "$TBL" ] || TBL=$(ip rule show | awk '/uidrange 1000000-/{for(i=1;i<=NF;i++) if($i=="lookup"){print $(i+1); exit}}')
      if [ -n "$TBL" ] && ! ip rule show | grep -q "12500:.*100.64.0.0/10"; then
        ip rule add to 100.64.0.0/10 uidrange 0-2000 lookup "$TBL" pref 12500 2>/dev/null || true
      fi
    fi
    sleep 10
  done
) >/dev/null 2>&1 &
