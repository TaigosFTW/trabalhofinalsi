#!/usr/bin/env bash

set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Este script deve ser executado como root." >&2
  exit 1
fi

readonly PROXY_IP="192.168.10.10"

iptables -F
iptables -X

iptables -P INPUT DROP
iptables -P OUTPUT DROP
iptables -P FORWARD DROP

iptables -A INPUT -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT
iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

iptables -A INPUT -p tcp --dport 2222 -m conntrack --ctstate NEW -j ACCEPT
iptables -A INPUT -p tcp -m multiport --dports 80,443 \
  -m conntrack --ctstate NEW -j ACCEPT
iptables -A OUTPUT -d "${PROXY_IP}" -p tcp --dport 80 \
  -m conntrack --ctstate NEW -j ACCEPT

iptables -A INPUT -m limit --limit 5/min --limit-burst 10 \
  -j LOG --log-prefix "iptables INPUT DROP: " --log-level 4
iptables -A OUTPUT -m limit --limit 5/min --limit-burst 10 \
  -j LOG --log-prefix "iptables OUTPUT DROP: " --log-level 4
iptables -A FORWARD -m limit --limit 5/min --limit-burst 10 \
  -j LOG --log-prefix "iptables FORWARD DROP: " --log-level 4

echo "Regras de firewall perimetral aplicadas."
