#!/usr/bin/env bash

set -uo pipefail

readonly PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly COMPOSE_FILE="${PROJECT_ROOT}/docker-compose.yml"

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

if ! command -v docker >/dev/null 2>&1; then
  printf 'ERRO: Docker Compose v2 é necessário para validar a configuração.\n' >&2
  exit 2
fi

if ! command -v python3 >/dev/null 2>&1; then
  printf 'ERRO: Python 3 é necessário para analisar a configuração normalizada.\n' >&2
  exit 2
fi

cd "$PROJECT_ROOT"

if compose_config="$(docker compose config --format json 2>/dev/null)"; then
  report_pass "docker-compose.yml é válido"
else
  report_fail "docker compose config não conseguiu validar docker-compose.yml"
  compose_config=""
fi

if [[ -n "$compose_config" ]]; then
  if port_result="$(python3 -c '
import json
import sys

config = json.load(sys.stdin)
services = config.get("services", {})
expected_ingress = {("80", "80"), ("443", "443")}
errors = []
firewall = services.get("firewall_ubuntu")

if firewall is None:
    errors.append("serviço firewall_ubuntu não encontrado")
else:
    actual_ingress = set()
    for port in firewall.get("ports", []):
        published = port.get("published")
        target = str(port.get("target", ""))
        if published is None:
            errors.append("firewall_ubuntu publica uma porta sem porta de host fixa")
        else:
            actual_ingress.add((str(published), target))
    if actual_ingress != expected_ingress:
        errors.append("firewall_ubuntu deve publicar somente 80:80 e 443:443")

for name, service in services.items():
    if name != "firewall_ubuntu" and service.get("ports"):
        errors.append(f"{name} publica portas no host")
    if service.get("network_mode") == "host":
        errors.append(f"{name} usa network_mode: host")

if errors:
    print("; ".join(errors))
    sys.exit(1)
' <<<"$compose_config" 2>&1)"; then
    report_pass "somente o firewall publica HTTP/HTTPS; serviços internos não publicam portas"
  else
    report_fail "exposição de rede no Compose: ${port_result}"
  fi

  if privilege_result="$(python3 -c '
import json
import sys

config = json.load(sys.stdin)
errors = []
expected_capabilities = {
    "firewall_ubuntu": {"NET_ADMIN"},
    "proxy_web": {"NET_ADMIN"},
    "backend_app": {"NET_ADMIN"},
    "database": {"NET_ADMIN"},
}
for name, service in config.get("services", {}).items():
    if service.get("privileged") is True:
        errors.append(f"{name} está em modo privileged")
    actual_capabilities = {
        str(capability).upper() for capability in service.get("cap_add", [])
    }
    allowed_capabilities = expected_capabilities.get(name, set())
    if actual_capabilities - allowed_capabilities:
        errors.append(f"{name} adiciona capacidades fora da allowlist")
    if actual_capabilities != allowed_capabilities:
        errors.append(f"{name} tem capacidades diferentes da allowlist")
    for volume in service.get("volumes", []):
        source = volume.get("source", "") if isinstance(volume, dict) else str(volume)
        if "/var/run/docker.sock" in source:
            errors.append(f"{name} monta o socket Docker")

if errors:
    print("; ".join(errors))
    sys.exit(1)
' <<<"$compose_config" 2>&1)"; then
    report_pass "sem modo privileged, capacidades altamente privilegiadas ou socket Docker montado"
  else
    report_fail "privilégios excessivos no Compose: ${privilege_result}"
  fi
fi

if python3 - "$COMPOSE_FILE" <<'PY'
import re
import sys

with open(sys.argv[1], encoding="utf-8") as compose_file:
    content = compose_file.read()

for line in content.splitlines():
    match = re.match(r"^\s*POSTGRES_PASSWORD\s*:\s*(.*?)\s*$", line)
    if not match:
        continue
    value = match.group(1).split("#", 1)[0].strip().strip("'\"")
    if value and not value.startswith("${"):
        sys.exit(1)
sys.exit(0)
PY
then
  report_pass "POSTGRES_PASSWORD não está definido como valor literal no Compose"
else
  report_fail "docker-compose.yml contém um valor literal para POSTGRES_PASSWORD"
fi

syntax_errors=0
while IFS= read -r -d '' file; do
  if bash -n "$file" 2>/dev/null; then
    :
  else
    printf 'FALHA: erro de sintaxe Bash em %s\n' "${file#"$PROJECT_ROOT"/}"
    ((syntax_errors += 1))
  fi
done < <(find "$PROJECT_ROOT" -type f \( -name '*.sh' -o -name '*.bash' \) \
  -not -path "$PROJECT_ROOT/.git/*" -print0)

if ((syntax_errors == 0)); then
  report_pass "arquivos .sh e .bash passam em bash -n"
else
  report_fail "${syntax_errors} arquivo(s) Bash com erro de sintaxe"
fi

printf '\nResultado: %d PASS, %d FALHA\n' "$passed" "$failed"
if ((failed > 0)); then
  exit 1
fi
