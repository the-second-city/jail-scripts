#!/bin/sh

if [ $# -ne 3 ]; then
    echo "Usage: setup-nginx-jail.sh <jail_name> <domain> <jail_ip>"
    echo "Example: setup-nginx-jail.sh mysite example.com 10.1.1.6"
    exit 1
fi

jail_name=$1
domain=$2
jail_ip=$3

# Create jail
echo "Creating jail..."
sudo bastille create "$jail_name" 14.3-RELEASE "$jail_ip" bastille0
sudo bastille pkg "$jail_name" install -y nginx py311-certbot py311-certbot-nginx

# Configure domain
echo "Configuring nginx for $domain..."
sudo bastille cmd "$jail_name" sed -i '' "s/server_name[[:space:]]*localhost;/server_name $domain;/" /usr/local/etc/nginx/nginx.conf
sudo bastille sysrc "$jail_name" nginx_enable=YES
sudo bastille service "$jail_name" nginx start
sudo bastille cmd "$jail_name" service nginx reload

# Set up certificate
echo "Getting Let's Encrypt certificate..."
sudo bastille cmd "$jail_name" certbot --nginx -d "$domain" --agree-tos -m admin@tiltowait.dev --no-eff-email
echo "Setting up auto-renewal..."
sudo bastille cmd "$jail_name" sh -c 'echo "0 0,12 * * * /usr/local/bin/certbot renew --quiet --post-hook \"/usr/sbin/service nginx reload\"" | crontab -'

echo ""
echo "Done! Add these to pf.conf:"
echo "rdr on \$ext_if proto tcp from any to (\$ext_if) port 80 -> $jail_ip port 80"
echo "rdr on \$ext_if proto tcp from any to (\$ext_if) port 443 -> $jail_ip port 443"
echo "pass in on \$ext_if proto tcp to $jail_ip port 80 keep state"
echo "pass in on \$ext_if proto tcp to $jail_ip port 443 keep state"
