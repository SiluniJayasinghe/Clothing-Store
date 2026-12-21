#!/bin/sh

set -eu

# Reload Nginx only when the production certificate is renewed.
if [ "${RENEWED_LINEAGE:-}" != "/etc/letsencrypt/live/clothing-store-production" ]; then
    exit 0
fi

# Validate the configuration before reloading.
/usr/sbin/nginx -t

# Load the renewed certificate.
/usr/bin/systemctl reload nginx

/usr/bin/logger -t clothing-store-certbot \
    "Nginx reloaded after successful production certificate renewal"