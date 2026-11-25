FROM php:8-apache

RUN apt-get update \
    && apt-get install -y --no-install-recommends iptables curl \
    && rm -rf /var/lib/apt/lists/*

COPY container-entrypoint.sh /usr/local/sbin/container-entrypoint
COPY index.php /var/www/html/index.php
RUN chmod 755 /usr/local/sbin/container-entrypoint \
    && chown root:root /usr/local/sbin/container-entrypoint /var/www/html/index.php

ENTRYPOINT ["/usr/local/sbin/container-entrypoint"]
