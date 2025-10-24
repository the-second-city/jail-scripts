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

echo "Running faceclaimer ..."
sudo bastille cmd "$JAIL_NAME" env GIN_MODE=release /root/bin/faceclaimer --base-url "https://$DOMAIN" --images-dir /images
