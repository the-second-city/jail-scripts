#!/bin/sh

if [ $# -ne 3 ]; then
  echo "Usage: $0 <jail_name> <jail_ip> <domain>"
fi

set -eu

JAIL_NAME="$1"
JAIL_IP="$2"
DOMAIN="$3"
STORAGE_BASE="/usr/local/bastille/jails/storage/root/"
FACECLAIMER_URL="https://github.com/the-second-city/faceclaimer.git"

echo "Creating jail $JAIL_NAME ..."
sudo bastille create "$JAIL_NAME" 14.3-RELEASE "$JAIL_IP" lo0

echo "Mounting directories ..."
sudo bastille cmd "$JAIL_NAME" mkdir /images
sudo bastille mount "$JAIL_NAME" "$STORAGE_BASE/site-storage/$DOMAIN" /images nullfs rw 0 0
sudo bastille cmd "$JAIL_NAME" mkdir -p bin
sudo bastille mount "$JAIL_NAME" "$STORAGE_BASE/build-artifacts" /root/bin nullfs rw 0 0

echo "Installing faceclaimer service ..."
TMPFILE=$(mktemp)
trap "rm -f $TMPFILE" EXIT

sudo bastille cmd "$JAIL_NAME" mkdir -p /usr/local/etc/rc.d
sed "s|__BASE_URL__|https://$DOMAIN|g" faceclaimer.rc.template > "$TMPFILE"
sudo bastille cp "$JAIL_NAME" "$TMPFILE" /usr/local/etc/rc.d/faceclaimer
sudo bastille cmd "$JAIL_NAME" chmod 755 /usr/local/etc/rc.d/faceclaimer

echo "Enabling and starting faceclaimer service ..."
sudo bastille sysrc "$JAIL_NAME" faceclaimer_enable=YES
sudo bastille service "$JAIL_NAME" faceclaimer start
