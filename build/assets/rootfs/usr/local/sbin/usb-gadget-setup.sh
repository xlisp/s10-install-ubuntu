#!/bin/sh
# Configure USB configfs gadget: NCM (network) + ACM (serial) + ADB (FunctionFS)
set -e
exec >/var/log/usb-gadget.log 2>&1
set -x

CONFIGFS=/sys/kernel/config
GADGET="$CONFIGFS/usb_gadget/g1"

mount -t configfs none "$CONFIGFS" 2>/dev/null || true

CUR_UDC=$(cat "$GADGET/UDC" 2>/dev/null | tr -d "[:space:]" || true)
if [ -n "$CUR_UDC" ]; then
    echo "gadget already bound to UDC $CUR_UDC"
    exit 0
fi

# Wait up to 10s for UDC to register
UDC=""
for i in 1 2 3 4 5 6 7 8 9 10; do
    UDC=$(ls /sys/class/udc 2>/dev/null | head -n 1)
    [ -n "$UDC" ] && break
    sleep 1
done
if [ -z "$UDC" ]; then
    echo "ERROR: no UDC available in /sys/class/udc" >&2
    exit 1
fi

mkdir -p "$GADGET"
echo 0x18d1  > "$GADGET/idVendor"    # Google (matches macOS/Linux adb)
echo 0x4ee7  > "$GADGET/idProduct"   # Composite Gadget (NCM + ACM + ADB)
echo 0x0100  > "$GADGET/bcdDevice"
echo 0x0200  > "$GADGET/bcdUSB"

mkdir -p "$GADGET/strings/0x409"
echo "s10-linux"               > "$GADGET/strings/0x409/serialnumber"
echo "Samsung S10 (Ubuntu)"    > "$GADGET/strings/0x409/product"
echo "S10 Linux Project"       > "$GADGET/strings/0x409/manufacturer"

mkdir -p "$GADGET/configs/c.1/strings/0x409"
echo "NCM+ACM+ADB" > "$GADGET/configs/c.1/strings/0x409/configuration"
echo 0x80      > "$GADGET/configs/c.1/bmAttributes"
echo 250       > "$GADGET/configs/c.1/MaxPower"

mkdir -p "$GADGET/functions/ncm.usb0"
mkdir -p "$GADGET/functions/acm.usb0"

# Stable MACs so macOS does not create a new interface each boot
echo 9a:44:f2:10:20:30 > "$GADGET/functions/ncm.usb0/host_addr"
echo 9a:44:f2:10:20:31 > "$GADGET/functions/ncm.usb0/dev_addr"

ln -sf "$GADGET/functions/ncm.usb0" "$GADGET/configs/c.1/f1"
ln -sf "$GADGET/functions/acm.usb0" "$GADGET/configs/c.1/f2"

# Add ADB via FunctionFS if adbd is installed
if [ -x /usr/lib/android-sdk/platform-tools/adbd ]; then
    mkdir -p "$GADGET/functions/ffs.adb"
    ln -sf "$GADGET/functions/ffs.adb" "$GADGET/configs/c.1/f3"
    mkdir -p /dev/usb-ffs/adb
    mountpoint -q /dev/usb-ffs/adb || mount -t functionfs adb /dev/usb-ffs/adb
    systemctl start --no-block adbd.service || true
    ADB_READY=0
    for i in 1 2 3 4 5 6 7 8 9 10; do
        if [ -e /dev/usb-ffs/adb/ep1 ]; then
            ADB_READY=1
            break
        fi
        sleep 0.5
    done
    if [ "$ADB_READY" != "1" ]; then
        echo "WARNING: adbd did not open ep1 in time; falling back to NCM+ACM"
        rm -f "$GADGET/configs/c.1/f3"
    fi
fi

echo "$UDC" > "$GADGET/UDC"
echo "gadget bound to $UDC"

# Immediately bring up the USB network interface with 172.16.42.1/24
sleep 1
NETIF=usb0
if [ -n "$NETIF" ]; then
    ip link set "$NETIF" up 2>/dev/null || true
    ip addr replace 172.16.42.1/24 dev "$NETIF" 2>/dev/null || true
    echo "configured $NETIF = 172.16.42.1/24"
fi
