#!/usr/bin/env bash

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Este script deve ser executado como root." >&2
  exit 1
fi

readonly DMZ_WEB="192.168.10.0/24"
readonly DMZ_APP="192.168.20.0/24"
readonly LAN_DB="10.0.50.0/24"

iptables -F
iptables -X

iptables -P INPUT DROP
iptables -P OUTPUT DROP
iptables -P FORWARD DROP

iptables -A INPUT -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT

iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
iptables -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

iptables -A INPUT -p tcp --dport 2222 -m conntrack --ctstate NEW -j ACCEPT
iptables -A INPUT -p tcp -m multiport --dports 80,443 \
  -m conntrack --ctstate NEW -j ACCEPT

iptables -A FORWARD -s "${DMZ_WEB}" -d "${DMZ_APP}" -p tcp \
  -m multiport --dports 80,443 -m conntrack --ctstate NEW -j ACCEPT
iptables -A FORWARD -s "${DMZ_APP}" -d "${LAN_DB}" -p tcp \
  --dport 5432 -m conntrack --ctstate NEW -j ACCEPT

iptables -A INPUT -m limit --limit 5/min --limit-burst 10 \
  -j LOG --log-prefix "iptables INPUT DROP: " --log-level 4
iptables -A OUTPUT -m limit --limit 5/min --limit-burst 10 \
  -j LOG --log-prefix "iptables OUTPUT DROP: " --log-level 4
iptables -A FORWARD -m limit --limit 5/min --limit-burst 10 \
  -j LOG --log-prefix "iptables FORWARD DROP: " --log-level 4

echo "Regras de firewall aplicadas."
