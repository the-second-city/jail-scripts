#!/bin/sh

if [ $# -ne 3 ]; then
  echo "Usage: $0 <jail_name> <jail_ip> <domain>"
fi

JAIL_NAME="$1"
JAIL_IP="$2"
DOMAIN="$3"
FACECLAIMER_URL="https://github.com/the-second-city/faceclaimer.git"

echo "Creating jail $JAIL_NAME ..."
sudo bastille create "$JAIL_NAME" 14.3-RELEASE "$JAIL_IP" lo0
sudo bastille pkg "$JAIL_NAME" install -y go git
sudo bastille cmd "$JAIL_NAME" mkdir /images
sudo bastille mount "$JAIL_NAME" "/usr/local/bastille/jails/storage/root/site-storage/$DOMAIN" /images nullfs rw 0 0

echo "Prepping faceclaimer ..."
sudo bastille cmd "$JAIL_NAME" git clone "$FACECLAIMER_URL" app
sudo bastille cmd "$JAIL_NAME" sh -c "cd app && ls && go build . && mv faceclaimer .."
sudo bastille cmd "$JAIL_NAME" rm -rf app

echo "Running faceclaimer ..."
sudo bastille cmd "$JAIL_NAME" ./faceclaimer --base-url "https://$DOMAIN" --images-dir /images
