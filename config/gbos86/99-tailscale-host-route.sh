#!/system/bin/sh
# Keep Tailscale reliable and CGNAT (100.64.0.0/10) routable for UID 0-2000
# (root sshd, shell adbd) when Tailscale VPN runs under HSUM User 10.

PIDFILE="/data/local/tmp/99-tailscale-host-route.pid"
if [ -r "$PIDFILE" ]; then
  oldpid=$(cat "$PIDFILE" 2>/dev/null || true)
  if [ -n "$oldpid" ] && kill -0 "$oldpid" 2>/dev/null; then
    kill "$oldpid" 2>/dev/null || true
    sleep 1
  fi
fi

# Prevent 15-minute wedged TCP sockets behind cellular/travel-router NATs
echo 8 > /proc/sys/net/ipv4/tcp_retries2 2>/dev/null || true
echo 60 > /proc/sys/net/ipv4/tcp_keepalive_time 2>/dev/null || true
echo 15 > /proc/sys/net/ipv4/tcp_keepalive_intvl 2>/dev/null || true
echo 4 > /proc/sys/net/ipv4/tcp_keepalive_probes 2>/dev/null || true

(
  doze_done=0
  while true; do
    # Clamp outbound TCP SYN MSS on wlan0 below cellular/tether PMTU blackholes
    if ! /system/bin/iptables -t mangle -C oem_mangle_post -o wlan0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1360 >/dev/null 2>&1; then
      /system/bin/iptables -t mangle -A oem_mangle_post -o wlan0 -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --set-mss 1360 >/dev/null 2>&1 || true
    fi

    # Exempt Tailscale from Android Doze once boot completes
    if [ "$doze_done" = "0" ] && [ "$(/system/bin/getprop sys.boot_completed 2>/dev/null)" = "1" ]; then
      if /system/bin/dumpsys deviceidle whitelist +com.tailscale.ipn >/dev/null 2>&1; then
        doze_done=1
      fi
    fi

    # Dynamically track active Tailscale tun[0-9]* table owning 100.64.0.0/10
    TBL=""
    for t in $(/system/bin/ip rule show | awk '/uidrange 1000000-/{for(i=1;i<=NF;i++) if($i=="lookup" && !seen[$(i+1)]++) print $(i+1)}'); do
      case "$t" in
        tun[0-9]*)
          if /system/bin/ip route show table "$t" 2>/dev/null | grep -qE "^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\."; then
            TBL="$t"
            break
          fi
          ;;
      esac
    done

    if [ -n "$TBL" ]; then
      CUR=$(/system/bin/ip rule show | awk '/^12500:/{for(i=1;i<=NF;i++) if($i=="lookup"){print $(i+1); exit}}')
      if [ "$CUR" != "$TBL" ]; then
        while /system/bin/ip rule del pref 12500 2>/dev/null; do :; done
        /system/bin/ip rule add to 100.64.0.0/10 uidrange 0-2000 lookup "$TBL" pref 12500 2>/dev/null || true
      fi
    fi
    sleep 10
  done
) </dev/null >/dev/null 2>&1 &
echo "$!" > "$PIDFILE"
