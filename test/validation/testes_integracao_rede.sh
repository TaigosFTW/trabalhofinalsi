#!/usr/bin/env bash

set -uo pipefail

readonly PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly PROXY_CONTAINER="proxy_web"
readonly APP_CONTAINER="backend_app"
readonly DB_CONTAINER="lan_db"
readonly APP_IP="192.168.10.5"
readonly DB_IP="10.0.50.10"
readonly DB_PORT="5432"
readonly PEER_CONTAINER="security-network-test-$$"

passed=0
failed=0

report_pass() {
  printf 'PASS: %s\n' "$1"
  ((passed += 1))
}

report_fail() {
  printf 'FALHA: %s\n' "$1"
  ((failed += 1))
}

cleanup() {
  docker rm -f "$PEER_CONTAINER" >/dev/null 2>&1 || true
}
trap cleanup EXIT

if ! command -v docker >/dev/null 2>&1; then
  printf 'ERRO: Docker é necessário para executar os testes de integração.\n' >&2
  exit 2
fi

cd "$PROJECT_ROOT"

for container in "$PROXY_CONTAINER" "$APP_CONTAINER" "$DB_CONTAINER"; do
  if ! docker inspect "$container" >/dev/null 2>&1; then
    printf 'ERRO: container %s não existe; inicie o laboratório primeiro.\n' \
      "$container" >&2
    exit 2
  fi
  if [[ "$(docker inspect --format '{{.State.Running}}' "$container")" != "true" ]]; then
    printf 'ERRO: container %s não está em execução.\n' "$container" >&2
    exit 2
  fi
done

db_network="$(docker inspect \
  --format '{{range $name, $_ := .NetworkSettings.Networks}}{{println $name}}{{end}}' \
  "$DB_CONTAINER" 2>/dev/null)"
if [[ -z "$db_network" || "$db_network" == *$'\n'* ]]; then
  printf 'ERRO: não foi possível identificar uma única rede do banco.\n' >&2
  exit 2
fi

app_image="$(docker inspect --format '{{.Config.Image}}' "$APP_CONTAINER" 2>/dev/null)"
if [[ -z "$app_image" ]] || ! docker image inspect "$app_image" >/dev/null 2>&1; then
  printf 'ERRO: não foi possível identificar a imagem local da aplicação.\n' >&2
  exit 2
fi

php_can_connect='
$socket = @fsockopen($argv[1], (int) $argv[2], $errno, $error, 3);
if ($socket === false) {
    fwrite(STDERR, "Conexão recusada ou bloqueada: $error ($errno)\n");
    exit(1);
}
fclose($socket);
'

if docker exec "$PROXY_CONTAINER" curl -fsS --connect-timeout 3 --max-time 5 \
  "http://${APP_IP}/" >/dev/null 2>&1; then
  report_pass "proxy -> aplicação:80 permitido"
else
  report_fail "proxy -> aplicação:80 deveria ser permitido"
fi

for port in 22 443; do
  probe_output="$(docker exec "$PROXY_CONTAINER" \
    curl -sS -v --connect-timeout 2 --max-time 4 -o /dev/null \
    "http://${APP_IP}:${port}/" 2>&1)"
  probe_status=$?

  if grep -Fq "Connected to ${APP_IP}" <<<"$probe_output"; then
    report_fail "proxy conseguiu abrir TCP para aplicação:${port}"
  elif [[ "$probe_status" -eq 7 || "$probe_status" -eq 28 ]]; then
    report_pass "proxy -> aplicação:${port} bloqueado"
  else
    report_fail "não foi possível confirmar o bloqueio proxy -> aplicação:${port} (curl ${probe_status})"
  fi
done

if docker exec "$APP_CONTAINER" php -r "$php_can_connect" "$DB_IP" "$DB_PORT" \
  >/dev/null 2>&1; then
  report_pass "aplicação -> PostgreSQL:5432 permitido"
else
  report_fail "aplicação -> PostgreSQL:5432 deveria ser permitido"
fi

for port in 5433 5434; do
  probe_output="$(docker exec "$APP_CONTAINER" php -r "$php_can_connect" \
    "$DB_IP" "$port" 2>&1)"
  probe_status=$?

  if [[ "$probe_status" -eq 1 ]]; then
    report_pass "aplicação -> PostgreSQL:${port} bloqueado"
  else
    report_fail "esperava conexão bloqueada da aplicação para PostgreSQL:${port} (código ${probe_status}; ${probe_output})"
  fi
done

peer_output="$(docker run --rm --name "$PEER_CONTAINER" \
  --network "$db_network" --entrypoint php "$app_image" \
  -r "$php_can_connect" "$DB_IP" "$DB_PORT" 2>&1)"
peer_status=$?
if [[ "$peer_status" -eq 1 ]]; then
  report_pass "peer temporário não autorizado -> PostgreSQL:5432 bloqueado"
else
  report_fail "esperava o bloqueio do peer temporário para PostgreSQL:5432 (código ${peer_status}; ${peer_output})"
fi

printf '\nResultado: %d PASS, %d FALHA\n' "$passed" "$failed"
if ((failed > 0)); then
  exit 1
fi
