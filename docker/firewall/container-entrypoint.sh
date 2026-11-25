#!/usr/bin/env bash

set -euo pipefail

/home/devops/scripts/firewall.sh

if [[ ! -s /run/nginx/lab.crt || ! -s /run/nginx/lab.key ]]; then
  openssl req -x509 -nodes -days 2 -newkey rsa:2048 \
    -keyout /run/nginx/lab.key \
    -out /run/nginx/lab.crt \
    -subj "/CN=localhost" >/dev/null 2>&1
  chmod 600 /run/nginx/lab.key
fi

nginx -t
/usr/sbin/sshd -D &
sshd_pid=$!
nginx -g "daemon off;" &
nginx_pid=$!

terminate() {
  kill "$nginx_pid" 2>/dev/null || true
  kill "$sshd_pid" 2>/dev/null || true
}
trap terminate EXIT

wait -n "$sshd_pid" "$nginx_pid"
