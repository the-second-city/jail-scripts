#!/bin/sh
if [ $# -lt 3 ]; then
    echo "Usage: setup-nginx-jail.sh <jail_name> <jail_ip> <domain1> [domain2] [domain3] ..."
    echo "Example: setup-nginx-jail.sh webserver 10.1.1.6 foo.com bar.com baz.com"
    exit 1
fi

jail_name=$1
jail_ip=$2
shift 2
domains="$@"

# Create jail
echo "Creating jail $jail_name..."
sudo bastille create "$jail_name" 14.3-RELEASE "$jail_ip" bastille0
sudo bastille pkg "$jail_name" install -y nginx py311-certbot py311-certbot-nginx

# Create directory structure
echo "Setting up directory structure..."
sudo bastille cmd "$jail_name" mkdir -p /usr/local/etc/nginx/sites-available
sudo bastille cmd "$jail_name" mkdir -p /usr/local/etc/nginx/sites-enabled
sudo bastille cmd "$jail_name" mkdir -p /var/log/nginx

# Copy base nginx config
echo "Copying nginx configuration file..."
sudo bastille cp "$jail_name" nginx.conf /usr/local/etc/nginx/nginx.conf
sudo bastille cp "$jail_name" default-server-template.conf /usr/local/etc/nginx/sites-available/000-default.conf
sudo bastille cmd "$jail_name" ln -sf /usr/local/etc/nginx/sites-available/000-default.conf /usr/local/etc/nginx/sites-enabled/

# Set ownership
sudo bastille cmd "$jail_name" chown -R www:www /usr/local/www
sudo bastille cmd "$jail_name" chmod -R 755 /usr/local/www

# Set up each domain
echo "Setting up domains..."
for domain in $domains; do
    echo "  - Configuring $domain..."

    # Create web directories
    sudo bastille cmd "$jail_name" mkdir -p "/usr/local/www/$domain"
    sudo bastille mount "$jail_name" "/usr/local/bastille/jails/storage/root/site-storage/$domain" "/usr/local/www/$domain" nullfs ro 0 0

    # Create site config from template
    sed "s/__DOMAIN_NAME__/$domain/g" domain.conf > "/tmp/${domain}.conf"
    sudo bastille cp "$jail_name" "/tmp/${domain}.conf" "/usr/local/etc/nginx/sites-available/${domain}.conf"
    rm "/tmp/${domain}.conf"

    # Enable site
    sudo bastille cmd "$jail_name" ln -sf "/usr/local/etc/nginx/sites-available/${domain}.conf" /usr/local/etc/nginx/sites-enabled/
done

# Test configuration
echo "Testing nginx configuration..."
sudo bastille cmd "$jail_name" nginx -t

# Enable and start nginx
echo "Starting nginx..."
sudo bastille sysrc "$jail_name" nginx_enable=YES
sudo bastille service "$jail_name" nginx start

# Set up certificates for all domains
echo "Getting Let's Encrypt certificates..."
domain_args=""
for domain in $domains; do
    domain_args="$domain_args -d $domain"
done
sudo bastille cmd "$jail_name" certbot --nginx $domain_args --agree-tos -m webmaster@tiltowait.dev --no-eff-email --staging

# Set up auto-renewal
echo "Setting up auto-renewal..."
sudo bastille cmd "$jail_name" sh -c 'echo "0 0,12 * * * /usr/local/bin/certbot renew --quiet --post-hook \"/usr/sbin/service nginx reload\"" | crontab -'

echo ""
echo "✓ Done! Jail $jail_name created serving domains: $domains"
echo ""
echo "Add these to your host's /etc/pf.conf:"
echo "rdr on \$ext_if proto tcp from any to (\$ext_if) port 80 -> $jail_ip port 80"
echo "rdr on \$ext_if proto tcp from any to (\$ext_if) port 443 -> $jail_ip port 443"
echo "pass in on \$ext_if proto tcp to $jail_ip port { 80 443 } keep state"
echo ""
echo "Then reload pf: sudo pfctl -f /etc/pf.conf"

