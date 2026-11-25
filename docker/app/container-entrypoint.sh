#!/bin/sh

set -eu

iptables -F
iptables -X
iptables -P INPUT DROP
iptables -P OUTPUT DROP
iptables -A INPUT -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT
iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
iptables -A INPUT -s 192.168.10.10 -p tcp --dport 80 \
  -m conntrack --ctstate NEW -j ACCEPT
iptables -A OUTPUT -d 10.0.50.10 -p tcp --dport 5432 \
  -m conntrack --ctstate NEW -j ACCEPT

exec "$@"
