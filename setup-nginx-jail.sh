#!/bin/sh
# Setup an nginx + lego bastille jail with HTTP-01 via webroot.
# - Starts nginx (HTTP only) first so ACME challenges are served.
# - Issues one certificate per domain (matches per-domain nginx cert paths).
# - Then enables HTTPS server blocks and reloads nginx.
# - Installs a cron-driven renewal script inside the jail.
#
# Usage: setup-nginx-jail.sh <jail_name> <jail_ip> <domain1> [domain2] ...
# Example: setup-nginx-jail.sh webserver 10.1.1.6 foo.com bar.com

# Exit if any command fails
# Exit if try to use an unset var
set -eu

if [ $# -lt 3 ]; then
  echo "Usage: $0 <jail_name> <jail_ip> <domain1> [domain2] ..."
  exit 1
fi

JAIL_NAME="$1"
JAIL_IP="$2"
shift 2
DOMAINS="$@"

EMAIL="admin@tiltowait.dev"
ACME_WEBROOT="/usr/local/www"
LEGO_PATH="/var/db/lego"
NGINX_CONF_DIR="/usr/local/etc/nginx"
SITES_AVAILABLE="$NGINX_CONF_DIR/sites-available"
SITES_ENABLED="$NGINX_CONF_DIR/sites-enabled"

# Temporary files (auto-clean)
cleanup() {
  [ -n "${TMP_NGINX_CONF:-}" ] && rm -f "$TMP_NGINX_CONF" || true
  [ -n "${TMP_DEFAULT_CONF:-}" ] && rm -f "$TMP_DEFAULT_CONF" || true
}
trap cleanup EXIT INT TERM

echo "Creating jail $JAIL_NAME..."
sudo bastille create "$JAIL_NAME" 14.3-RELEASE "$JAIL_IP" bastille0
sudo bastille pkg "$JAIL_NAME" install -y nginx lego

echo "Preparing filesystem..."
sudo bastille cmd "$JAIL_NAME" mkdir -p "$SITES_AVAILABLE" "$SITES_ENABLED" /var/log/nginx "$ACME_WEBROOT/.well-known/acme-challenge"
sudo bastille cmd "$JAIL_NAME" chown -R www:www "$ACME_WEBROOT"
sudo bastille cmd "$JAIL_NAME" chmod -R 755 "$ACME_WEBROOT"

# Build nginx.conf (self-contained)
TMP_NGINX_CONF="$(mktemp -t nginx.conf)"
cat > "$TMP_NGINX_CONF" <<'EOF'
user www;
worker_processes auto;
error_log /var/log/nginx/error.log warn;
pid /var/run/nginx.pid;

events {
    worker_connections 1024;
    use kqueue;
}

http {
    include mime.types;
    default_type application/octet-stream;

    log_format main '$remote_addr - $remote_user [$time_local] "$request" '
                    '$status $body_bytes_sent "$http_referer" '
                    '"$http_user_agent" "$http_x_forwarded_for"';
    access_log /var/log/nginx/access.log main;

    sendfile on;
    tcp_nopush on;
    tcp_nodelay on;
    keepalive_timeout 65;
    types_hash_max_size 2048;
    server_tokens off;

    client_max_body_size 10M;
    client_body_timeout 12;
    client_header_timeout 12;
    send_timeout 10;

    gzip on;
    gzip_vary on;
    gzip_proxied any;
    gzip_comp_level 6;
    gzip_types text/plain text/css text/xml text/javascript
               application/json application/javascript application/xml+rss
               application/rss+xml font/truetype font/opentype
               application/vnd.ms-fontobject image/svg+xml;

    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header X-Content-Type-Options "nosniff" always;
    add_header X-XSS-Protection "1; mode=block" always;

    limit_req_zone $binary_remote_addr zone=general:10m rate=10r/s;
    limit_req_zone $binary_remote_addr zone=images:10m rate=30r/s;

    include /usr/local/etc/nginx/sites-enabled/*;
}
EOF
sudo bastille cp "$JAIL_NAME" "$TMP_NGINX_CONF" "$NGINX_CONF_DIR/nginx.conf"

# Default "catch-all" server (kept minimal; unmatched names closed with 444)
TMP_DEFAULT_CONF="$(mktemp -t default.conf)"
cat > "$TMP_DEFAULT_CONF" <<'EOF'
server {
    listen 80 default_server;
    server_name _;
    return 444;
}
EOF
sudo bastille cp "$JAIL_NAME" "$TMP_DEFAULT_CONF" "$SITES_AVAILABLE/000-default.conf"
sudo bastille cmd "$JAIL_NAME" ln -sf "$SITES_AVAILABLE/000-default.conf" "$SITES_ENABLED/000-default.conf"

# Per-domain setup (HTTP first)
echo "Configuring domains (HTTP, ACME-ready)..."
for domain in $DOMAINS; do
  echo "  - $domain"
  # Create site storage mount point in jail and host source path
  sudo bastille cmd "$JAIL_NAME" mkdir -p "$ACME_WEBROOT/$domain"
  HOST_SRC="/usr/local/bastille/jails/storage/root/site-storage/$domain"
  sudo mkdir -p "$HOST_SRC"
  # Mount read-only site content into jail
  sudo bastille mount "$JAIL_NAME" "$HOST_SRC" "$ACME_WEBROOT/$domain" nullfs ro 0 0 || true

  # HTTP-only server: serve ACME, redirect everything else to HTTPS
  TMP_HTTP="$(mktemp -t ${domain}.http.conf)"
  cat > "$TMP_HTTP" <<'EOF'
server {
    listen 80;
    server_name __DOMAIN_NAME__;

    # ACME challenges must not be redirected
    location ^~ /.well-known/acme-challenge/ {
        root /usr/local/www;
        default_type "text/plain";
        try_files $uri =404;
    }

    # Redirect the rest to HTTPS
    location / {
        return 301 https://$host$request_uri;
    }

    access_log /var/log/nginx/__DOMAIN_NAME__-access.log main;
    error_log  /var/log/nginx/__DOMAIN_NAME__-error.log warn;
}
EOF
  # Substitute placeholders
  sed -e "s/__DOMAIN_NAME__/$domain/g" "$TMP_HTTP" > "${TMP_HTTP}.out"
  sudo bastille cp "$JAIL_NAME" "${TMP_HTTP}.out" "$SITES_AVAILABLE/${domain}.http.conf"
  rm -f "$TMP_HTTP" "${TMP_HTTP}.out"
  sudo bastille cmd "$JAIL_NAME" ln -sf "$SITES_AVAILABLE/${domain}.http.conf" "$SITES_ENABLED/${domain}.http.conf"
done

echo "Testing nginx configuration..."
sudo bastille cmd "$JAIL_NAME" nginx -t

echo "Starting nginx (HTTP only)..."
sudo bastille sysrc "$JAIL_NAME" nginx_enable=YES
sudo bastille service "$JAIL_NAME" nginx start

# Issue certificates per domain (one cert per name)
OK_DOMAINS=""
FAILED_DOMAINS=""

echo "Requesting Let's Encrypt certificates (webroot mode)..."
for domain in $DOMAINS; do
  echo "  - Issuing for $domain ..."
  if sudo bastille cmd "$JAIL_NAME" lego --email="$EMAIL" \
      --accept-tos \
      --http \
      --http.webroot="$ACME_WEBROOT" \
      --path="$LEGO_PATH" \
      -d "$domain" \
      run; then
    OK_DOMAINS="$OK_DOMAINS $domain"
  else
    echo "    ERROR: Issuance failed for $domain" >&2
    FAILED_DOMAINS="$FAILED_DOMAINS $domain"
  fi
done

if [ -n "$FAILED_DOMAINS" ]; then
  echo ""
  echo "Some domains failed to issue certificates:$FAILED_DOMAINS" >&2
  echo "HTTPS will only be enabled for successfully issued domains." >&2
fi

# Enable HTTPS server blocks for successfully issued domains
echo "Enabling HTTPS for issued domains..."
for domain in $OK_DOMAINS; do
  [ -n "$domain" ] || continue
  TMP_HTTPS="$(mktemp -t ${domain}.https.conf)"
  cat > "$TMP_HTTPS" <<'EOF'
server {
    listen 443 ssl http2;
    server_name __DOMAIN_NAME__;

    ssl_certificate     /var/db/lego/certificates/__DOMAIN_NAME__.crt;
    ssl_certificate_key /var/db/lego/certificates/__DOMAIN_NAME__.key;

    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers HIGH:!aNULL:!MD5;
    ssl_prefer_server_ciphers on;

    root /usr/local/www/__DOMAIN_NAME__;
    index index.html;

    limit_req zone=general burst=20 nodelay;

    access_log /var/log/nginx/__DOMAIN_NAME__-access.log main;
    error_log  /var/log/nginx/__DOMAIN_NAME__-error.log warn;

    location /images/ {
        alias /usr/local/www/__DOMAIN_NAME__/images/;
        limit_req zone=images burst=50 nodelay;

        expires 7d;
        add_header Cache-Control "public, immutable";

        sendfile on;
        tcp_nopush on;

        location ~* \.(php|pl|py|rb|sh|cgi)$ {
            deny all;
        }
    }

    location / {
        try_files $uri $uri/ =404;
    }

    location ~ /\. {
        deny all;
        access_log off;
        log_not_found off;
    }
}
EOF
  sed -e "s/__DOMAIN_NAME__/$domain/g" "$TMP_HTTPS" > "${TMP_HTTPS}.out"
  sudo bastille cp "$JAIL_NAME" "${TMP_HTTPS}.out" "$SITES_AVAILABLE/${domain}.https.conf"
  rm -f "$TMP_HTTPS" "${TMP_HTTPS}.out"
  sudo bastille cmd "$JAIL_NAME" ln -sf "$SITES_AVAILABLE/${domain}.https.conf" "$SITES_ENABLED/${domain}.https.conf"
done

echo "Validating final nginx configuration..."
sudo bastille cmd "$JAIL_NAME" nginx -t
echo "Reloading nginx..."
sudo bastille service "$JAIL_NAME" nginx reload

# Install renewal script and cron
if [ -n "$OK_DOMAINS" ]; then
  echo "Installing renewal script and cron..."
  DOMAINS_LINE="$(echo "$OK_DOMAINS" | awk '{$1=$1};1')" # trim
  sudo bastille cmd "$JAIL_NAME" sh -c "cat > /usr/local/sbin/renew-certs.sh <<'EOSH'
#!/bin/sh
set -eu
EMAIL=\"$EMAIL\"
ACME_WEBROOT=\"$ACME_WEBROOT\"
LEGO_PATH=\"$LEGO_PATH\"
DOMAINS=\"$DOMAINS_LINE\"
RC=0
for d in \$DOMAINS; do
  /usr/local/bin/lego --email=\"\$EMAIL\" --http --http.webroot=\"\$ACME_WEBROOT\" --path=\"\$LEGO_PATH\" -d \"\$d\" renew --days 30 || RC=1
done
# Always try to reload; if any renewed, nginx picks them up
/usr/sbin/service nginx reload || true
exit \$RC
EOSH
chmod +x /usr/local/sbin/renew-certs.sh
crontab -l 2>/dev/null | grep -v '/usr/local/sbin/renew-certs.sh' | crontab - || true
echo '0 3 * * * /usr/local/sbin/renew-certs.sh' | crontab -
"

  echo ""
  echo "✓ Done! Jail $JAIL_NAME created."
  echo "Issued and enabled HTTPS for:$OK_DOMAINS"
  [ -n "$FAILED_DOMAINS" ] && echo "Failed (HTTP only):$FAILED_DOMAINS"
else
  echo ""
  echo "No certificates were issued. HTTP remains active for ACME. Please check logs and retry." >&2
  exit 1
fi

