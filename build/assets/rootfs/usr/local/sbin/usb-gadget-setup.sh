#!/bin/sh
# Configure USB configfs gadget: NCM (network for macOS/Linux) + ACM (serial console)
set -e
exec >/var/log/usb-gadget.log 2>&1
set -x

CONFIGFS=/sys/kernel/config
GADGET="$CONFIGFS/usb_gadget/g1"

mount -t configfs none "$CONFIGFS" 2>/dev/null || true

if [ -e "$GADGET/UDC" ] && [ -s "$GADGET/UDC" ]; then
    echo "gadget already bound to UDC $(cat "$GADGET/UDC")"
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
echo 0x1d6b  > "$GADGET/idVendor"    # Linux Foundation
echo 0x0104  > "$GADGET/idProduct"   # Multifunction Composite Gadget
echo 0x0100  > "$GADGET/bcdDevice"
echo 0x0200  > "$GADGET/bcdUSB"

mkdir -p "$GADGET/strings/0x409"
echo "s10-linux"               > "$GADGET/strings/0x409/serialnumber"
echo "Samsung S10 (Ubuntu)"    > "$GADGET/strings/0x409/product"
echo "S10 Linux Project"       > "$GADGET/strings/0x409/manufacturer"

mkdir -p "$GADGET/configs/c.1/strings/0x409"
echo "NCM+ACM" > "$GADGET/configs/c.1/strings/0x409/configuration"
echo 0x80      > "$GADGET/configs/c.1/bmAttributes"
echo 250       > "$GADGET/configs/c.1/MaxPower"

mkdir -p "$GADGET/functions/ncm.usb0"
mkdir -p "$GADGET/functions/acm.usb0"

# Stable MACs so macOS does not create a new interface each boot
echo 9a:44:f2:10:20:30 > "$GADGET/functions/ncm.usb0/host_addr"
echo 9a:44:f2:10:20:31 > "$GADGET/functions/ncm.usb0/dev_addr"

ln -sf "$GADGET/functions/ncm.usb0" "$GADGET/configs/c.1/f1"
ln -sf "$GADGET/functions/acm.usb0" "$GADGET/configs/c.1/f2"

echo "$UDC" > "$GADGET/UDC"
echo "gadget bound to $UDC"

# Immediately bring up the USB network interface with 172.16.42.1/24
sleep 1
NETIF=$(ls /sys/class/net 2>/dev/null | grep -v '^lo$' | head -n 1)
if [ -n "$NETIF" ]; then
    ip link set "$NETIF" up 2>/dev/null || true
    ip addr replace 172.16.42.1/24 dev "$NETIF" 2>/dev/null || true
    echo "configured $NETIF = 172.16.42.1/24"
fi
