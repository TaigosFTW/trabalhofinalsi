#!/usr/bin/env bash
# ==============================================================================
# FIREWALL IPTABLES - POLITICA DE MENOR PRIVILEGIO (DEFAULT DENY)
# Pilares da Triade CID atendidos: CONFIDENCIALIDADE e DISPONIBILIDADE
#
# Arquitetura de redes:
#   - lan    (192.168.10.0/24): fw_ubuntu, lan_proxy e eth0 do lan_app
#   - lan_db (10.0.50.0/24)   : eth1 do lan_app e lan_db (PostgreSQL)
#   * O firewall NAO possui interface na lan_db (isolamento fisico/logico total)
# ==============================================================================

# Modo estrito: encerra se qualquer comando falhar ou variavel nao existir
set -euo pipefail

# Garante execucao como root (manipular iptables exige privilegio administrativo)
if [[ "${EUID}" -ne 0 ]]; then
  echo "Este script deve ser executado como root." >&2
  exit 1
fi

# ------------------------------------------------------------------------------
# 1. DEFINICAO DE REDES E IPs FIXOS (alinhados com o docker-compose.yml)
# ------------------------------------------------------------------------------
readonly LAN="192.168.10.0/24"
readonly PROXY_IP="192.168.10.10"      # Container lan_proxy (Nginx)
readonly APP_LAN_IP="192.168.10.5"     # Interface eth0 do lan_app (fala com o proxy)

# IP autorizado para administracao via SSH (porta 2222)
# Em testes locais via Docker, ajuste para o IP do gateway/host de administracao
readonly ADMIN_SRC="203.0.113.45/32"

# ------------------------------------------------------------------------------
# 2. LIMPEZA DE REGRAS ANTERIORES (tabelas filter e nat)
# ------------------------------------------------------------------------------
iptables -F
iptables -X
iptables -t nat -F
iptables -t nat -X

# ------------------------------------------------------------------------------
# 3. POLITICA PADRAO: DEFAULT DENY (Politica de Menor Privilegio)
# Tudo que nao for explicitamente liberado abaixo sera descartado (DROP)
# ------------------------------------------------------------------------------
iptables -P INPUT DROP
iptables -P OUTPUT DROP
iptables -P FORWARD DROP

# ------------------------------------------------------------------------------
# 4. LOOPBACK (comunicacao interna do proprio container firewall)
# ------------------------------------------------------------------------------
iptables -A INPUT -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT

# ------------------------------------------------------------------------------
# 5. FILTRAGEM POR ESTADO DE CONEXAO (Firewall Stateful - conntrack)
# ------------------------------------------------------------------------------
# Bloqueia pacotes malformados, corrompidos ou fora de sequencia (ataques de evasao)
iptables -A INPUT -m conntrack --ctstate INVALID -j DROP
iptables -A FORWARD -m conntrack --ctstate INVALID -j DROP

# Permite respostas de conexoes ja autorizadas (evita abrir portas de retorno)
iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
iptables -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

# ------------------------------------------------------------------------------
# 6. ACESSO ADMINISTRATIVO SSH (Porta 2222) + ANTI BRUTE-FORCE
# IMPORTANTE: o bloqueio (recent) vem ANTES do ACCEPT (iptables le de cima para baixo)
# ------------------------------------------------------------------------------
# Registra cada nova tentativa de conexao TCP na porta 2222 na lista "SSH"
iptables -A INPUT -p tcp --dport 2222 -m conntrack --ctstate NEW \
  -m recent --name SSH --set

# Se o mesmo IP fizer 5 ou mais tentativas novas em 60 segundos, descarta (anti forca bruta)
iptables -A INPUT -p tcp --dport 2222 -m conntrack --ctstate NEW \
  -m recent --name SSH --update --seconds 60 --hitcount 5 -j DROP

# Libera SSH apenas para o IP do administrador autorizado
iptables -A INPUT -p tcp -s "${ADMIN_SRC}" --dport 2222 \
  -m conntrack --ctstate NEW -j ACCEPT

# ------------------------------------------------------------------------------
# 7. NAT (DNAT + MASQUERADE): REDIRECIONA TRAFEGO WEB EXTERNO PARA O NGINX
# Tudo que chega ao firewall nas portas 80/443 e encaminhado ao lan_proxy
# ------------------------------------------------------------------------------
iptables -t nat -A PREROUTING -p tcp -m multiport --dports 80,443 \
  -j DNAT --to-destination "${PROXY_IP}"

# MASQUERADE garante que a resposta do Nginx volte pelo firewall ate o cliente
iptables -t nat -A POSTROUTING -d "${PROXY_IP}" -p tcp -m multiport --dports 80,443 \
  -j MASQUERADE

# ------------------------------------------------------------------------------
# 8. REGRAS DE ENCAMINHAMENTO (FORWARD) - IMPEDE MOVIMENTACAO LATERAL
# ------------------------------------------------------------------------------
# Autoriza o trafego web externo (pos-DNAT) chegar ao lan_proxy nas portas 80/443
iptables -A FORWARD -d "${PROXY_IP}" -p tcp \
  -m multiport --dports 80,443 -m conntrack --ctstate NEW -j ACCEPT

# Autoriza apenas o proxy (lan_proxy) a falar com a aplicacao (lan_app eth0) em 80/443
iptables -A FORWARD -s "${PROXY_IP}" -d "${APP_LAN_IP}" -p tcp \
  -m multiport --dports 80,443 -m conntrack --ctstate NEW -j ACCEPT

# ------------------------------------------------------------------------------
# 9. LOGS DE AUDITORIA (com limite de taxa para evitar lotacao de disco / DoS)
# Registra ate 5 pacotes bloqueados por minuto (rajada de 10) antes do DROP final
# ------------------------------------------------------------------------------
iptables -A INPUT -m limit --limit 5/min --limit-burst 10 \
  -j LOG --log-prefix "iptables INPUT DROP: " --log-level 4
iptables -A OUTPUT -m limit --limit 5/min --limit-burst 10 \
  -j LOG --log-prefix "iptables OUTPUT DROP: " --log-level 4
iptables -A FORWARD -m limit --limit 5/min --limit-burst 10 \
  -j LOG --log-prefix "iptables FORWARD DROP: " --log-level 4

echo "Regras de firewall aplicadas."
