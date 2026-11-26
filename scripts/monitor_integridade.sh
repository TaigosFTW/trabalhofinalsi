#!/usr/bin/env bash
# ==============================================================================
# Monitoramento simples de integridade e firewall (Pilar: Integridade - CID)
# Uso:
#   ./monitor_integridade.sh init   -> cria a linha de base (hashes SHA-256)
#   ./monitor_integridade.sh check  -> valida arquivos criticos e o firewall
# ==============================================================================

# Encerra o script se algum comando falhar
set -e

# Arquivo com os hashes originais (somente root acessa)
MANIFESTO="/var/lib/integridade.sha256"

# Arquivo de log simples com data e hora das verificacoes
LOG="/var/log/integridade.log"

# Arquivos essenciais monitorados:
# - firewall.sh      : regras de seguranca do firewall
# - sshd_config      : configuracao do servidor SSH
# - /etc/environment : variaveis de ambiente do sistema
# - /etc/passwd      : lista de usuarios (detecta contas criadas sem permissao)
ARQUIVOS=(
  "/home/devops/scripts/firewall.sh"
  "/etc/ssh/sshd_config"
  "/etc/environment"
  "/etc/passwd"
)

# Exibe a mensagem na tela e grava no log com data e hora
registrar_log() {
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG"
}

case "${1:-}" in
  init)
    # Gera o hash SHA-256 de cada arquivo listado e salva no manifesto
    sha256sum "${ARQUIVOS[@]}" > "$MANIFESTO"

    # Permisao 600: apenas o root pode ler ou alterar o manifesto (menor privilegio)
    chmod 600 "$MANIFESTO"

    registrar_log "INIT: Manifesto de integridade criado em $MANIFESTO"
    ;;

  check)
    # Garante que o manifesto foi criado antes de tentar validar
    if [[ ! -f "$MANIFESTO" ]]; then
      registrar_log "ERRO: Manifesto nao encontrado. Execute '$0 init' primeiro."
      exit 1
    fi

    # 1. Confere se algum arquivo critico foi alterado ou removido
    if sha256sum -c "$MANIFESTO" --quiet; then
      registrar_log "OK: Integridade dos arquivos criticos preservada."
    else
      registrar_log "ALERTA: Alteracao detectada em arquivo critico!"
      exit 1
    fi

    # 2. Monitoramento simples do firewall: confirma que as politicas padrao continuam DROP
    if iptables -S | grep -q -- "-P INPUT DROP" && \
       iptables -S | grep -q -- "-P FORWARD DROP" && \
       iptables -S | grep -q -- "-P OUTPUT DROP"; then
      registrar_log "OK: Firewall ativo com politicas padrao DROP."
    else
      registrar_log "ALERTA: Politica padrao do firewall foi alterada!"
      exit 1
    fi
    ;;

  *)
    echo "Uso: $0 init | check"
    exit 1
    ;;
esac
