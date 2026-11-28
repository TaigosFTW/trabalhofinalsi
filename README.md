# Trabalho Final de Segurança da Informação

Laboratório Docker Compose para demonstrar segmentação de rede, filtragem com
`iptables` e comunicação entre um proxy Nginx, uma aplicação PHP e PostgreSQL.
É um ambiente didático, não uma configuração pronta para produção.

## Arquitetura atual

![Diagrama da arquitetura de rede e segmentação Docker Compose](Diagrama.jpg)

O Compose cria duas redes bridge:

| Rede | Sub-rede | Serviços conectados |
| --- | --- | --- |
| `lan` | `192.168.10.0/24` | `firewall_ubuntu`, `proxy_web`, `backend_app` |
| `lan_db` | `10.0.50.0/24` | `backend_app`, `database` |

Endereços configurados:

| Serviço | Container | Endereço |
| --- | --- | --- |
| `firewall_ubuntu` | `fw_ubuntu` | `192.168.10.254` em `lan` |
| `proxy_web` | `lan_proxy` | `192.168.10.10` em `lan` |
| `backend_app` | `lan_app` | `192.168.10.5` em `lan`; `10.0.50.5` em `lan_db` |
| `database` | `lan_db` | `10.0.50.10` em `lan_db` |

O firewall está conectado somente a `lan`. O tráfego da aplicação para o banco
segue diretamente pela rede Docker `lan_db`, não atravessa o firewall. O
firewall configura políticas padrão `DROP`, regras de encaminhamento para o
tráfego web e DNAT das portas publicadas para o proxy. A configuração SSH
permite novas conexões apenas do endereço `203.0.113.45/32` definido em
`scripts/firewall.sh`.

O Nginx está configurado para ouvir apenas na porta 80. Embora o Compose publique
a porta 443 e o firewall tenha uma regra DNAT para ela, não há listener TLS
configurado; HTTPS não está funcional nesta versão. A aplicação exibe uma
resposta de texto e testa se consegue abrir uma conexão TCP com o PostgreSQL;
ela não implementa operações SQL nem uma loja virtual completa.

## Estrutura do repositório

```text
.
├── Dockerfile                     # imagem Ubuntu do firewall e servidor SSH
├── docker-compose.yml             # serviços, redes, portas e healthchecks
├── docker/
│   ├── app/
│   │   ├── Dockerfile              # Apache/PHP
│   │   └── index.php               # endpoint e teste de conexão TCP ao banco
│   ├── database/
│   │   └── Dockerfile              # PostgreSQL
│   └── proxy/
│       ├── Dockerfile              # Nginx
│       └── default.conf            # proxy reverso para a aplicação
├── scripts/
│   ├── firewall.sh                 # regras iptables, DNAT e logging
│   └── monitor_integridade.sh      # manifesto SHA-256 e verificação do firewall
└── test/
    └── stress/
        └── stress_test.py          # teste sequencial de 3.000 requisições HTTP
```

## Pré-requisitos

- Docker Engine em execução;
- Docker Compose v2 (`docker compose`);
- Bash e Python 3 para validar/executar os scripts locais.

O container do firewall requer a capacidade `NET_ADMIN`, já declarada no
Compose, e suporte do host a `net.ipv4.ip_forward`.

## Executar o projeto

Na raiz do repositório, valide a configuração e construa/inicie os serviços:

```bash
docker compose config --quiet
docker compose up -d --build
```

Confira o estado e acesse a aplicação:

```bash
docker compose ps
curl -i http://localhost/
```

Uma resposta HTTP `200` deve incluir `E-commerce Backend (lan_app) - ONLINE` e
`Conexao com Banco de Dados (10.0.50.10:5432 via eth1): OK`. Se a conexão com o
banco falhar, o endpoint retorna HTTP `503`.

Para acompanhar os logs e encerrar o laboratório:

```bash
docker compose logs -f
docker compose down
```

`docker compose down` remove os containers e as redes criadas pelo Compose.

## Validar e testar

### Sintaxe e configuração

```bash
bash -n scripts/firewall.sh scripts/monitor_integridade.sh
python3 -m py_compile test/stress/stress_test.py
docker compose config --quiet
git diff --check
```

### Construção e regras do firewall

O teste abaixo constrói a imagem do firewall, aplica o script em um container
descartável com `NET_ADMIN` e verifica as políticas, o DNAT e a regra proxy →
aplicação:

```bash
docker build -t trabalhofinalsi-firewall:test .

docker run --rm --cap-add NET_ADMIN --entrypoint /bin/bash \
  trabalhofinalsi-firewall:test -lc '
  /home/devops/scripts/firewall.sh &&
  iptables -S INPUT | grep -q -- "-P INPUT DROP" &&
  iptables -S OUTPUT | grep -q -- "-P OUTPUT DROP" &&
  iptables -S FORWARD | grep -q -- "-P FORWARD DROP" &&
  iptables -t nat -C PREROUTING -p tcp -m multiport --dports 80,443 \
    -j DNAT --to-destination 192.168.10.10 &&
  iptables -C FORWARD -s 192.168.10.10 -d 192.168.10.5 \
    -p tcp -m multiport --dports 80,443 -m conntrack --ctstate NEW -j ACCEPT &&
  echo "firewall policy test: PASS"
  '
```

Esse teste verifica a instalação das regras; não substitui um teste de tráfego
entre containers.

### Estado dos serviços e comunicação

Com o Compose em execução:

```bash
docker compose ps
docker exec fw_ubuntu cat /proc/sys/net/ipv4/ip_forward
docker exec fw_ubuntu iptables -S
docker inspect lan_proxy --format '{{json .NetworkSettings.Networks}}'
docker inspect lan_app --format '{{json .NetworkSettings.Networks}}'
docker inspect lan_db --format '{{json .NetworkSettings.Networks}}'
```

O encaminhamento no firewall deve retornar `1`. A inspeção deve mostrar o
proxy somente em `lan`, a aplicação em `lan` e `lan_db`, e o banco somente em
`lan_db`. Verifique também a resposta completa pelo proxy:

```bash
curl -i http://localhost/
```

O resultado `200` e a mensagem de conexão ao banco `OK` confirmam o caminho
cliente → firewall/proxy → aplicação e a conexão TCP da aplicação ao banco.
Essa última conexão é direta pela bridge `lan_db`, não uma regra de
encaminhamento do firewall.

### Monitor de integridade

O script monitora arquivos predefinidos dentro do container do firewall e as
políticas padrão `DROP`. Execute como root no container; a linha de base deve
ser criada antes da verificação:

```bash
docker exec fw_ubuntu /home/devops/scripts/monitor_integridade.sh init
docker exec fw_ubuntu /home/devops/scripts/monitor_integridade.sh check
```

O manifesto fica em `/var/lib/integridade.sha256` e o log em
`/var/log/integridade.log`. `check` retorna código diferente de zero se os
hashes divergirem, algum arquivo monitorado estiver ausente ou as políticas
esperadas do firewall tiverem sido alteradas.

### Teste de carga HTTP

O script envia 3.000 requisições HTTP sequenciais. Por padrão, usa
`127.0.0.1:80`; as variáveis `TARGET_HOST` e `TARGET_PORT` permitem escolher
outro destino. Execute somente contra o laboratório ou um serviço autorizado:

```bash
python3 test/stress/stress_test.py
TARGET_HOST=localhost TARGET_PORT=80 python3 test/stress/stress_test.py
```

O resumo apresenta sucessos, falhas e códigos HTTP observados. Não é um teste
de carga concorrente nem um teste automatizado de desempenho.

## Segurança e limitações

As imagens e o Compose contêm credenciais fixas de desenvolvimento (`devops` /
`ecommerce2026` e senha PostgreSQL `root_seguro`). O endereço de administração
SSH também é um valor de exemplo (`203.0.113.45/32`). Não exponha este
laboratório em uma rede não confiável nem reutilize esses valores; antes de
qualquer uso real, substitua as credenciais por configuração segura e revise
as regras, o acesso SSH e a configuração TLS.
