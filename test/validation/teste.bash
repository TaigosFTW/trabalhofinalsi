#!/usr/bin/env bash

set -euo pipefail

readonly PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly CONTAINER_NAME="fw_ubuntu"
readonly SSH_PORT="2222"

cd "$PROJECT_ROOT"

if ! command -v docker >/dev/null 2>&1; then
  echo "ERRO: Docker não está instalado ou não está no PATH." >&2
  exit 1
fi

if ! compose_config="$(docker compose config 2>&1)"; then
  echo "ERRO: não foi possível validar a configuração do Compose." >&2
  echo "$compose_config" >&2
  exit 1
fi

failed=0

if grep -Eq "^[[:space:]]*published:[[:space:]]*['\"]?${SSH_PORT}['\"]?([[:space:]]|$)" \
  <<<"$compose_config"; then
  echo "FALHA: a porta ${SSH_PORT} está publicada no Docker Compose."
  failed=1
else
  echo "PASS: a porta ${SSH_PORT} não está publicada no Docker Compose."
fi

if grep -Eq "^[[:space:]]*iptables[[:space:]]+-A[[:space:]]+INPUT.*--dports?[[:space:]].*${SSH_PORT}([,[:space:]]|$)" \
  scripts/firewall.sh; then
  echo "FALHA: o script do firewall permite entrada na porta ${SSH_PORT}."
  failed=1
else
  echo "PASS: o script do firewall não permite entrada na porta ${SSH_PORT}."
fi

if ! docker inspect "$CONTAINER_NAME" >/dev/null 2>&1; then
  echo "ERRO: o container ${CONTAINER_NAME} não existe; inicie o projeto para validar o estado ativo." >&2
  exit 1
fi

if [[ "$(docker inspect --format '{{.State.Running}}' "$CONTAINER_NAME")" != "true" ]]; then
  echo "ERRO: o container ${CONTAINER_NAME} não está em execução." >&2
  exit 1
fi

if docker port "$CONTAINER_NAME" 2>/dev/null \
  | grep -Eq "^${SSH_PORT}/tcp ->"; then
  echo "FALHA: o container em execução ainda publica a porta ${SSH_PORT}."
  failed=1
else
  echo "PASS: o container em execução não publica a porta ${SSH_PORT}."
fi

if docker exec "$CONTAINER_NAME" iptables -S INPUT 2>/dev/null \
  | grep -Eq "^-A INPUT .*--dports?[[:space:]].*${SSH_PORT}([,[:space:]]|$)"; then
  echo "FALHA: o firewall ativo permite entrada na porta ${SSH_PORT}."
  failed=1
else
  echo "PASS: o firewall ativo não permite entrada na porta ${SSH_PORT}."
fi

if [[ "$failed" -ne 0 ]]; then
  echo "Resultado: FALHA — remova as referências à porta SSH e recrie o container."
  exit 1
fi

echo "Resultado: PASS — a porta SSH não está configurada nem ativa."
