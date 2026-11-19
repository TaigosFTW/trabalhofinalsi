#!/usr/bin/env bash

set -euo pipefail

readonly DEFAULT_MANIFEST="/var/lib/integrity/sha256sums"
readonly DEFAULT_TARGETS=(
  "/home/devops/scripts"
  "/etc/ssh/sshd_config"
)

usage() {
  echo "Uso: $0 init|check [manifesto] [arquivo ou diretório ...]" >&2
  exit 2
}

[[ $# -ge 1 ]] || usage

action="$1"
manifest="${2:-$DEFAULT_MANIFEST}"
shift
shift || true

if [[ $# -eq 0 ]]; then
  targets=("${DEFAULT_TARGETS[@]}")
else
  targets=("$@")
fi

collect_files() {
  local target

  for target in "${targets[@]}"; do
    if [[ -f "$target" ]]; then
      printf '%s\n' "$target"
    elif [[ -d "$target" ]]; then
      find "$target" -type f -print
    else
      echo "Alvo não encontrado: $target" >&2
      return 1
    fi
  done | sort -u
}

case "$action" in
  init)
    mapfile -t files < <(collect_files)
    [[ ${#files[@]} -gt 0 ]] || {
      echo "Nenhum arquivo encontrado para monitorar." >&2
      exit 1
    }

    mkdir -p "$(dirname "$manifest")"
    temporary_manifest="$(mktemp "${manifest}.XXXXXX")"
    trap 'rm -f "$temporary_manifest"' EXIT

    {
      echo "# integrity-manifest-v1"
      for target in "${targets[@]}"; do
        [[ -d "$target" ]] && echo "# target-dir: $target"
      done
      sha256sum "${files[@]}"
    } > "$temporary_manifest"

    chmod 600 "$temporary_manifest"
    mv "$temporary_manifest" "$manifest"
    echo "Manifesto criado: $manifest"
    ;;

  check)
    [[ -f "$manifest" ]] || {
      echo "Manifesto não encontrado: $manifest" >&2
      exit 1
    }

    if ! sha256sum -c --strict "$manifest"; then
      echo "Falha de integridade detectada." >&2
      exit 1
    fi

    expected_files="$(mktemp)"
    current_files="$(mktemp)"
    trap 'rm -f "$expected_files" "$current_files"' EXIT

    awk 'substr($0, 1, 1) != "#" { print substr($0, 67) }' "$manifest" |
      sort -u > "$expected_files"

    while IFS= read -r target_dir; do
      find "$target_dir" -type f
    done < <(sed -n 's/^# target-dir: //p' "$manifest") |
      sort -u > "$current_files"

    additions="$(comm -13 "$expected_files" "$current_files")"
    if [[ -n "$additions" ]]; then
      echo "Falha de integridade: arquivo novo detectado." >&2
      printf '%s\n' "$additions" >&2
      exit 1
    fi

    echo "Integridade validada: nenhum arquivo novo detectado."
    ;;

  *)
    usage
    ;;
esac
