#!/bin/sh

if [ $# -lt 2 ]; then
  echo "Usage: setup-storage-jail.sh <jail_name> <domain1> [domain2] [domain3] ..."
  echo "Example: setup-storage-jail.sh storage foo.com bar.com baz.com"
  exit 1
fi

jail_name=$1
shift 1
domains="$@"

echo "Creating storage jail with no network access"
sudo bastille create "$jail_name" 14.3-RELEASE 127.0.0.1 lo0

echo "Setting up site storage ..."
for domain in $domains; do
  echo "  - Configuring $domain ..."
  sudo bastille cmd "$jail_name" mkdir -p "/site-storage/$domain"
done

echo "Setting ownership ..."
sudo bastille cmd "$jail_name" chown -R 80:80 /site-storage
sudo bastille cmd "$jail_name" chmod -R 755 /site-storage

echo ""
echo "✓ Done! Storage jail $jail_name created"
echo ""
echo "To mount into nginx jail, run:"
echo "sudo bastille mount webserver /usr/local/bastille/jails/$jail_name/root/site-storage/pcs1.tiltowait.dev /usr/local/www/pcs1.tiltowait.dev nullfs ro 0 0"
