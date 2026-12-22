#!/bin/sh
set -e
stty -F /dev/ttyS0 115200
exec >/dev/ttyS0 2>&1
echo BOOT
stty -F /dev/ttyS1 raw -echo 115200 -crtscts clocal
modprobe e1000
ip link set lo up
ip addr add 203.0.113.70/32 dev lo
for d in /sys/class/net/*; do
 if [ "$(cat "$d/address")" = "00:50:56:00:24:72" ]; then
  n=${d##*/}
  ip link set "$n" up
  for x in 252 253 254; do ip addr add 192.168.247.$x/24 dev "$n"; done
  ip -6 addr add fd24:7::254/64 dev "$n"
 fi
done
if ip -4 route | grep -q "^default "; then exit 1; fi
sleep 5
exec /opt/cklab