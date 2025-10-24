#!/bin/sh

if [ $# -lt 1 ]; then
  echo "Usage: setup-storage-jail.sh <domain1> [domain2] [domain3] ..."
  echo "Example: setup-storage-jail.sh storage foo.com bar.com baz.com"
  exit 1
fi

set -eu

jail_name="storage"
shift 1
domains="$@"

echo "Creating storage jail with no network access"
sudo bastille create "$jail_name" 14.3-RELEASE 127.0.0.2 lo0

echo "Setting up site storage ..."
for domain in $domains; do
  echo "  - Configuring $domain ..."
  sudo bastille cmd "$jail_name" mkdir -p "/site-storage/$domain"
done

echo "Setting up misc storage ..."
sudo bastille cmd "$jail_name" mkdir -p /build-artifacts

echo "Setting ownership ..."
sudo bastille cmd "$jail_name" chown -R 80:80 /site-storage
sudo bastille cmd "$jail_name" chmod -R 755 /site-storage
sudo bastille cmd "$jail_name" chown -R 1001:1001 /build-artifacts
sudo bastille cmd "$jail_name" chmod -R 755 /build-artifacts

echo ""
echo "✓ Done! Storage jail $jail_name created"
echo ""
echo "To mount into other jails:"
echo ""
echo "For nginx (site storage):"
echo "  sudo bastille mount nginx /usr/local/bastille/jails/$jail_name/root/site-storage/domain.com /usr/local/www/domain.com nullfs ro 0 0"
echo ""
echo "For service jails (build artifacts):"
echo "  sudo bastille mount bot-jail /usr/local/bastille/jails/$jail_name/root/build-artifacts /artifacts nullfs ro 0 0"
