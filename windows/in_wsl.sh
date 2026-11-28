#!/bin/bash
# Runs inside WSL as root. Usage: in_wsl.sh check [MAKE] | install [MAKE] | prepare [le|dual] [MAKE] |
#   run KIT_DIR [SECONDS] | forget | relay KIT_DIR [relay options] | restore
# MAKE is the adapter's: intel realtek broadcom qualcomm csr other.
CONF=/etc/bluetooth/main.conf
BACKUP=$CONF.anypad.bak
VHCI=/sys/devices/platform/vhci_hcd.0

# ---- Firmware for adapters that lose it when Windows hands them over (Realtek, Broadcom,
# Qualcomm). WSL's kernel can't read the distro's /lib/firmware, and can't unpack .zst.
# So: unpack the adapter's files once into FW_STORE, share them through /mnt/wsl (seen by
# the kernel too), and point the kernel there. See microsoft/WSL issue 41048.
FW_ROOT=${ANYPAD_FW_ROOT:-/lib/firmware}
FW_STORE=${ANYPAD_FW_STORE:-/var/lib/anypad/firmware}
FW_MOUNT=/mnt/wsl/anypad-firmware
FW_PATH=/sys/module/firmware_class/parameters/path

fw_dirs() {
  case "$1" in
    realtek) echo rtl_bt ;;
    broadcom) echo brcm ;;
    qualcomm) echo qca ar3k ;;
    other) echo rtl_bt brcm qca ar3k ;;
  esac
}
fw_package() {
  case "$1" in
    realtek) echo linux-firmware-realtek ;;
    broadcom) echo linux-firmware-broadcom-wireless ;;
    qualcomm) echo linux-firmware-qualcomm-wireless ;;
  esac
}
fw_have() {      # the firmware package's files are there, and can be unpacked
  local d
  for d in $(fw_dirs "$1"); do
    [ -n "$(ls -A "$FW_ROOT/$d" 2> /dev/null)" ] || return 1
  done
  python3 -c 'import compression.zstd' 2> /dev/null || command -v zstd > /dev/null
}
fw_setup() {
  local dirs
  dirs=$(fw_dirs "$1")
  [ -n "$dirs" ] || return 0
  mkdir -p "$FW_STORE" || return 1
  python3 - "$FW_ROOT" "$FW_STORE" $dirs << 'PY' || return 1
import os, subprocess, sys
root, store, dirs = sys.argv[1], sys.argv[2], sys.argv[3:]
try:
    from compression import zstd
    unpack = zstd.decompress
except ImportError:
    def unpack(data):
        return subprocess.run(["zstd", "-dcq"], input=data, stdout=subprocess.PIPE, check=True).stdout
new = 0
for d in dirs:
    for here, _, files in os.walk(os.path.join(root, d)):
        for f in files:
            src = os.path.join(here, f)
            dst = os.path.join(store, os.path.relpath(here, root), f[:-4] if f.endswith(".zst") else f)
            try:
                if os.path.exists(dst) and os.path.getmtime(dst) >= os.path.getmtime(src):
                    continue
                with open(src, "rb") as i:
                    data = i.read()
                if f.endswith(".zst"):
                    data = unpack(data)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                with open(dst + ".part", "wb") as o:
                    o.write(data)
                os.replace(dst + ".part", dst)
                new += 1
            except (OSError, subprocess.CalledProcessError) as e:
                print("skipped %s: %s" % (src, e))
print("Adapter firmware ready for WSL's kernel (%d file(s) unpacked now)" % new)
PY
  mkdir -p "$FW_MOUNT" || return 1
  mountpoint -q "$FW_MOUNT" || mount --bind "$FW_STORE" "$FW_MOUNT" || return 1
  echo -n "$FW_MOUNT" > "$FW_PATH"
}
fw_undo() {
  [ "$(cat "$FW_PATH" 2> /dev/null)" = "$FW_MOUNT" ] && printf '\n' > "$FW_PATH"
  mountpoint -q "$FW_MOUNT" 2> /dev/null && umount "$FW_MOUNT"
  rmdir "$FW_MOUNT" 2> /dev/null
  return 0
}

# A USB device is a Bluetooth adapter if it, or one of its interfaces, has class e0.
is_bluetooth() {
  local d=/sys/bus/usb/devices/$1
  [ "$(cat "$d/idVendor" 2> /dev/null)" = 8087 ] && return 0     # Intel, as tested before
  [ "$(cat "$d/bDeviceClass" 2> /dev/null)" = e0 ] && return 0
  cat "$d/$1":*/bInterfaceClass 2> /dev/null | grep -qx e0
}

# Give the adapter back from the Linux side. Safe to run more than once.
release() {
  systemctl stop bluetooth < /dev/null 2>/dev/null
  [ -f $BACKUP ] && cp $BACKUP $CONF && rm $BACKUP && echo "WSL's Bluetooth settings restored"
  modprobe -r btusb 2>/dev/null
  [ -r $VHCI/status ] || return 0
  # status lines: hub port state speed dev sockfd local_busid; only detach Bluetooth adapters
  while read -r hub port sta rest; do
    busid=${rest##* }
    is_bluetooth "$busid" || continue
    echo $((10#$port)) > $VHCI/detach 2>/dev/null
  done < <(tail -n +2 $VHCI/status)
  fw_undo
}
SELF=$(readlink -f "$0")
case "$1" in
  check)
    command -v bluetoothctl > /dev/null && python3 -c 'import dbus, gi' 2> /dev/null || exit 0
    if [ -n "$(fw_package "$2")" ] && ! fw_have "$2"; then echo "missing: firmware for the $2 adapter"; exit 0; fi
    echo anypad-packages-ok
    ;;
  install)
    export DEBIAN_FRONTEND=noninteractive
    apt-get update || exit 1
    extra=()
    pkg=$(fw_package "$2")
    if [ -n "$pkg" ]; then
      # Older Ubuntu has one big linux-firmware package instead of one per make.
      apt-cache show "$pkg" > /dev/null 2>&1 || pkg=linux-firmware
      extra+=("$pkg")
      python3 -c 'import compression.zstd' 2> /dev/null || extra+=(zstd)
    fi
    apt-get install -y --no-install-recommends bluez python3-dbus python3-gi "${extra[@]}"
    ;;
  prepare)
    if ! command -v bluetoothctl > /dev/null || ! python3 -c 'import dbus, gi' 2> /dev/null; then
      echo "Missing packages in WSL. Run this in WSL, then start again:"
      echo "  sudo apt update && sudo apt install -y bluez python3-dbus python3-gi"
      exit 3
    fi
    if [ -n "$(fw_package "$3")" ] && ! fw_have "$3"; then
      echo "Missing firmware for the $3 adapter in WSL. Run this in WSL, then start again:"
      echo "  sudo apt update && sudo apt install -y $(fw_package "$3") zstd"
      exit 3
    fi
    # cmac and ecdh must be loaded by hand: the kernel cannot load them itself in WSL.
    for m in vhci-hcd bluetooth cmac ecdh_generic btintel; do modprobe $m || exit 1; done
    case "${3:-intel}" in
      intel|csr) fw_undo ;;     # Intel keeps the firmware Windows loaded; CSR needs none
      *) fw_setup "$3" || { echo "FAIL: preparing the adapter's firmware for WSL"; exit 1; } ;;
    esac
    [ -f $BACKUP ] || cp $CONF $BACKUP
    sed -i -e '/^[#[:space:]]*DeviceID[[:space:]]*=/d' -e '/^[#[:space:]]*JustWorksRepairing[[:space:]]*=/d' $CONF
    # "confirm" lets a phone that forgot us pair again; the relay's pairing limit decides.
    sed -i '/^\[General\]/a JustWorksRepairing = confirm' $CONF
    sed -i '/^\[General\]/a DeviceID = usb:045e:0b13:0509' $CONF
    # A gamepad needs only Bluetooth LE. Over classic Bluetooth, iOS also tries audio services.
    sed -i '/^[#[:space:]]*ControllerMode[[:space:]]*=/d' $CONF
    [ "${2:-le}" = dual ] || sed -i '/^\[General\]/a ControllerMode = le' $CONF
    grep -q '^DeviceID = usb:045e:0b13:0509' $CONF && echo "Xbox ID set in WSL's Bluetooth settings"
    ;;
  run|relay)
    modprobe btusb < /dev/null || exit 1
    for i in $(seq 1 30); do [ -e /sys/class/bluetooth/hci0 ] && break; sleep 0.5; done
    if [ ! -e /sys/class/bluetooth/hci0 ]; then
      echo "FAIL: Linux did not see the adapter"
      dmesg | grep -iE "bluetooth|firmware" | tail -8
      need=$(dmesg | grep -oE "Direct firmware load for [^ ]+ failed" | tail -1 | cut -d' ' -f5)
      [ -n "$need" ] && echo "FAIL: the adapter needs the firmware file $need, which WSL's kernel could not find. Install your adapter's firmware package in WSL; see windows/README.md."
      exit 1
    fi
    sleep 2
    systemctl restart bluetooth < /dev/null; sleep 3
    # btmgmt needs a terminal, so give it one.
    settings=$(timeout 6 script -qec "btmgmt info" /dev/null < /dev/null 2> /dev/null | grep -m1 "current settings")
    case "$settings" in
      *br/edr*) echo "Bluetooth: LE and classic" ;;
      *" le"*) echo "Bluetooth: LE only" ;;
      *) echo "Bluetooth: mode not known" ;;
    esac
    cd "$2" || exit 1
    if [ "$1" = relay ]; then
      shift 2
      # If Windows kills us without warning (closed window, crash), this still releases the adapter.
      setsid bash "$SELF" guard $$ < /dev/null > /dev/null 2>&1 &
      PYTHONDONTWRITEBYTECODE=1 python3 -u -W ignore relay.py --stdin "$@"
      exit $?
    fi
    if [ -n "$3" ]; then
      PYTHONDONTWRITEBYTECODE=1 timeout -s INT "$3" python3 -u pairing_test.py
    else
      PYTHONDONTWRITEBYTECODE=1 python3 -u pairing_test.py
    fi
    ;;
  guard)
    trap '' HUP INT TERM
    while kill -0 "$2" 2>/dev/null; do sleep 0.5; done
    sleep 1
    pkill -INT -f 'relay.py --stdin' && sleep 3
    release
    ;;
  forget)
    # Moved aside, not deleted: they stay in /var/lib/anypad-forgotten.
    [ -e /sys/class/bluetooth/hci0 ] && { echo "Stop the controller first."; exit 1; }
    systemctl stop bluetooth < /dev/null 2>/dev/null
    shopt -s nullglob
    n=0
    for d in /var/lib/bluetooth/*/??:??:??:??:??:??; do
      keep="/var/lib/anypad-forgotten/$(date +%Y%m%d-%H%M%S)"
      mkdir -p "$keep" && mv "$d" "$keep/" && n=$((n+1))
    done
    echo "saved pairings moved aside: $n"
    ;;
  restore)
    release
    true
    ;;
esac
