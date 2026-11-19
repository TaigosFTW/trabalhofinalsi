# Trabalho Final de Segurança da Informação

Laboratório Docker para estudar segmentação de rede, firewall e comunicação
entre camadas de uma aplicação de e-commerce.

## Estado atual

Os scripts de segurança estão implementados, a estrutura YAML do Compose está
válida e o laboratório possui roteamento entre as três redes pelo firewall.
As credenciais ainda são valores de desenvolvimento e devem ser substituídas
antes de qualquer uso real.

Também existem credenciais fixas apenas para desenvolvimento no
[Dockerfile](Dockerfile) e no Compose. Elas devem ser substituídas por
variáveis de ambiente ou secrets antes de qualquer uso real.

## Arquitetura planejada

O projeto define três redes isoladas:

| Rede | Sub-rede | Serviço | Endereço |
| --- | --- | --- | --- |
| `dmz_web` | `192.168.10.0/24` | Proxy Nginx | `192.168.10.10` |
| `dmz_app` | `192.168.20.0/24` | PHP 8 com Apache | `192.168.20.5` |
| `lan_db` | `10.0.50.0/24` | PostgreSQL 15 | `10.0.50.10` |

O `firewall_ubuntu` está planejado como roteador central, com os endereços
`192.168.10.254`, `192.168.20.254` e `10.0.50.254`.

### Serviços planejados

- **`firewall_ubuntu`**: Ubuntu 24.04 com `iptables`, ferramentas de rede,
  OpenSSH, Nmap, GnuPG, sudo e Vim.
- **`proxy_web`**: `nginx:alpine`, na DMZ web.
- **`backend_app`**: `php:8-apache`, na DMZ da aplicação.
- **`database`**: `postgres:15-alpine`, na LAN do banco de dados.

## Scripts de segurança

### Firewall

O [scripts/firewall.sh](scripts/firewall.sh) exige execução como root e:

- Define `DROP` como política padrão em `INPUT`, `OUTPUT` e `FORWARD`;
- Permite loopback e conexões `ESTABLISHED,RELATED`;
- Permite SSH na porta `2222` e HTTP/HTTPS nas portas `80/443`;
- Permite DMZ web → DMZ aplicação nas portas `80/443`;
- Permite DMZ aplicação → banco somente na porta PostgreSQL `5432`;
- Registra pacotes bloqueados com limite de frequência.

O script limpa as regras existentes antes de aplicar a política. Ele é
executado automaticamente pelo `CMD` do container `firewall_ubuntu` antes do
início do SSH.

As imagens do proxy, aplicação e banco incluem `iproute2` e rotas estáticas
para os próximos segmentos. O firewall habilita `net.ipv4.ip_forward=1`, de
modo que os fluxos entre redes atravessem sua cadeia `FORWARD`.

### Monitoramento de integridade

O [scripts/monitor_integridade.sh](scripts/monitor_integridade.sh) suporta:

```text
init  [manifesto] [arquivo ou diretório ...]
check [manifesto] [arquivo ou diretório ...]
```

`init` cria um manifesto SHA-256. `check` detecta arquivos alterados,
removidos ou adicionados e retorna código diferente de zero quando encontra
uma divergência.

## Pré-requisitos

- Bash;
- Docker Engine;
- Docker Compose v2 (`docker compose`);
- Permissão para executar containers com `NET_ADMIN` nos testes do firewall.

## Validação dos scripts

### 1. Sintaxe

```bash
bash -n scripts/firewall.sh scripts/monitor_integridade.sh
git diff --check
```

### 2. Teste do monitor de integridade

O teste abaixo verifica estado original, alteração, restauração, remoção e
adição de arquivos:

```bash
set -u
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT
mkdir "$test_dir/critical"

printf 'original\n' > "$test_dir/critical/config.conf"
printf 'stable\n' > "$test_dir/critical/policy.conf"

bash scripts/monitor_integridade.sh init "$test_dir/manifest" \
  "$test_dir/critical"
bash scripts/monitor_integridade.sh check "$test_dir/manifest"

printf 'altered\n' > "$test_dir/critical/config.conf"
if bash scripts/monitor_integridade.sh check "$test_dir/manifest"; then
  echo "Falha: alteração não detectada"
  exit 1
fi

printf 'original\n' > "$test_dir/critical/config.conf"
bash scripts/monitor_integridade.sh check "$test_dir/manifest"

rm "$test_dir/critical/policy.conf"
if bash scripts/monitor_integridade.sh check "$test_dir/manifest"; then
  echo "Falha: remoção não detectada"
  exit 1
fi

printf 'stable\n' > "$test_dir/critical/policy.conf"
printf 'new\n' > "$test_dir/critical/new.conf"
if bash scripts/monitor_integridade.sh check "$test_dir/manifest"; then
  echo "Falha: adição não detectada"
  exit 1
fi

echo "integrity scenarios: PASS"
```

### 3. Teste do firewall no container

Construa a imagem e aplique as regras em um container descartável:

```bash
docker build -t trabalhofinalsi-firewall:test .

docker run --rm --cap-add NET_ADMIN --entrypoint /bin/bash \
  trabalhofinalsi-firewall:test -lc '
  /home/devops/scripts/firewall.sh &&
  iptables -S INPUT | grep -q -- "-P INPUT DROP" &&
  iptables -S OUTPUT | grep -q -- "-P OUTPUT DROP" &&
  iptables -S FORWARD | grep -q -- "-P FORWARD DROP" &&
  iptables -C FORWARD -s 192.168.20.0/24 -d 10.0.50.0/24 \
    -p tcp --dport 5432 -m conntrack --ctstate NEW -j ACCEPT &&
  if iptables -C FORWARD -s 192.168.10.0/24 -d 10.0.50.0/24 \
    -p tcp --dport 5432 -m conntrack --ctstate NEW -j ACCEPT 2>/dev/null; then
    exit 1
  fi &&
  echo "firewall policy test: PASS"
  '
```

O teste confirma as políticas padrão, o acesso aplicação → banco e a
ausência de uma permissão direta web → banco.

## Validação do Compose

```bash
docker compose config --quiet
```

Para confirmar os serviços declarados:

```bash
docker compose config --services
```

O resultado esperado contém `firewall_ubuntu`, `proxy_web`, `backend_app` e
`database`. Para validar também a construção da imagem:

```bash
docker compose build firewall_ubuntu
```

Depois dessas validações, os serviços podem ser iniciados com:

```bash
docker compose up -d --build
```

## Testes de integração e isolamento

Com os serviços em execução, confirme o estado:

```bash
docker compose ps
docker exec fw_ubuntu cat /proc/sys/net/ipv4/ip_forward
docker exec fw_ubuntu iptables -S FORWARD
docker exec dmz1_proxy ip route
docker exec dmz2_app ip route
docker exec lan_db ip route
```

O encaminhamento deve retornar `1` e as rotas dos serviços devem apontar os
segmentos remotos para o endereço do firewall.

Teste os fluxos permitidos:

```bash
# Proxy -> aplicação: porta 80
docker exec dmz1_proxy nc -z -w 3 192.168.20.5 80

# Aplicação -> banco: porta 5432
docker exec dmz2_app php -r \
  '$s=@fsockopen("10.0.50.10",5432,$e,$m,5); exit($s===false ? 1 : 0);'
```

Teste a movimentação lateral que deve ser bloqueada:

```bash
if docker exec dmz1_proxy nc -z -w 3 10.0.50.10 5432; then
  echo "Falha: proxy alcançou diretamente o banco"
  exit 1
fi
echo "Bloqueio lateral: PASS"
```

O resultado esperado é:

- Proxy → aplicação: permitido;
- Aplicação → banco na porta `5432`: permitido;
- Proxy → banco: bloqueado;
- Portas não autorizadas: bloqueadas.

## Próximos passos

1. Substituir credenciais fixas por variáveis de ambiente ou Docker secrets.
2. Adicionar healthchecks para os serviços.
3. Executar scans autorizados de portas e registrar os contadores do firewall.

# FEEDBACK ROTINAS
1. Arquitetura precisa ser vertical - firewall vai até DMZ 1, mas n comunica com restante, principalmente BD, fazer hardening de acord com as camadas
2. DMZ 1, DMZ 2, LAN BANCO estão em redes diferentes, garantir comunicação entre cada componente