# Trabalho Final de Segurança da Informação

## Arquitetura atual

O projeto acompanha a topologia definida em `docker-compose.yml`. 

```text
Cliente
  │ HTTP :80 / HTTPS :443
  ▼
firewall_ubuntu (192.168.10.254, 10.0.50.254)
  │ proxy reverso local via HTTP
  ▼
proxy_web (192.168.10.10) ──HTTP──► backend_app (192.168.10.5)
                                             │ PostgreSQL :5432
                                             ▼
                                      database (10.0.50.10)
```

| Rede Docker | Sub-rede | Serviços conectados |
| --- | --- | --- |
| `lan` | `192.168.10.0/24` | Firewall, proxy e aplicação |
| `lan_db` | `10.0.50.0/24` | Firewall, aplicação e banco |

O proxy e a aplicação compartilham a rede `lan`; a aplicação e o banco
compartilham `lan_db`. Portanto, o tráfego entre pares na mesma bridge Docker
não é roteado pelo firewall central. Para respeitar essa topologia sem alterar
o Compose, as regras de acesso entre pares são aplicadas nos próprios
containers: proxy, aplicação e banco.

O firewall recebe as portas publicadas pelo host, aplica as políticas locais e
encaminha HTTP/HTTPS ao proxy reverso. O TLS usa um certificado autoassinado
gerado em runtime, apenas para o laboratório. O SSH administrativo escuta na
porta `2222`.

## Regras de acesso

- Firewall: entrada SSH `2222` e HTTP/HTTPS `80/443`; saída HTTP somente para
  `proxy_web`; `FORWARD` bloqueado.
- Proxy: aceita HTTP do firewall e pode iniciar conexões HTTP para a aplicação.
- Aplicação: aceita HTTP somente do proxy e pode iniciar conexões PostgreSQL
  somente para `10.0.50.10:5432`.
- Banco: aceita PostgreSQL somente da aplicação `10.0.50.5`.
- As políticas locais `INPUT` e `OUTPUT` dos containers são `DROP` por padrão,
  com loopback e conexões estabelecidas permitidos.

Essas regras reduzem o acesso lateral dentro das bridges. Isso não transforma
o firewall central em roteador para o tráfego entre serviços que compartilham
uma bridge; para obter esse desenho seria necessário mudar a topologia do
Compose, o que este trabalho não faz.

## Arquivos relevantes

```text
.
├── Dockerfile
├── docker-compose.yml
├── docker/
│   ├── app/          # Imagem da aplicação e filtro local
│   ├── database/     # Imagem PostgreSQL e filtro local
│   ├── firewall/     # Proxy de borda HTTP/HTTPS
│   └── proxy/        # Nginx reverso e filtro local
├── scripts/
│   ├── firewall.sh
│   └── monitor_integridade.sh
└── test/
    └── stress/
        └── stress_test.py
```

## Pré-requisitos

- Docker Engine;
- Docker Compose v2 (`docker compose`);
- Bash e `curl` no host;
- Permissão para executar containers com `NET_ADMIN`.

## Construir e iniciar

```bash
docker compose config --quiet
docker compose build
docker compose up -d
docker compose ps
```

Espere até os serviços aparecerem como `healthy`. Para ver detalhes:

```bash
docker compose ps
docker compose logs --tail=100 firewall_ubuntu proxy_web backend_app database
```

## Testes funcionais

### Entrada HTTP e HTTPS

O endpoint HTTP deve responder com a página da aplicação:

```bash
curl -fsS http://localhost/ | grep -q "Loja de demonstração"
```

O HTTPS de laboratório usa certificado autoassinado; `-k` desativa apenas a
verificação de confiança do certificado durante este teste:

```bash
curl -kfsS https://localhost/ | grep -q "Loja de demonstração"
```

### Fluxos permitidos

Proxy → aplicação na porta HTTP:

```bash
docker exec proxy_web curl -fsS http://192.168.10.5/ \
  | grep -q "Loja de demonstração"
```

Aplicação → PostgreSQL na porta `5432`:

```bash
docker exec backend_app php -r \
  '$s=@fsockopen("10.0.50.10",5432,$e,$m,3); if (!$s) {fwrite(STDERR,"DB indisponível: $m\n"); exit(1);} fclose($s);'
```

### Fluxos que devem ser bloqueados

Proxy → aplicação em porta diferente de HTTP:

```bash
if docker exec proxy_web curl --connect-timeout 2 -fsS \
  http://192.168.10.5:22/ >/dev/null 2>&1; then
  echo "FALHA: proxy alcançou porta não autorizada da aplicação"
  exit 1
fi
echo "Bloqueio proxy -> aplicação:22: PASS"
```

Aplicação → PostgreSQL em porta diferente de `5432`:

```bash
docker exec backend_app php -r \
  '$s=@fsockopen("10.0.50.10",5433,$e,$m,3); if ($s) {fclose($s); exit(1);} echo "Bloqueio aplicação -> banco:5433: PASS\n";'
```

Um peer temporário na rede do banco, que não seja a aplicação autorizada,
também deve ser bloqueado:

```bash
if docker run --rm --network trabalhofinalsi_lan_db \
  --entrypoint /bin/sh busybox:1.36 \
  -c 'nc -z -w 2 10.0.50.10 5432'; then
  echo "FALHA: peer não autorizado conectou ao PostgreSQL"
  exit 1
fi
echo "Bloqueio de peer não autorizado: PASS"
```

### Regras e healthchecks

```bash
docker exec fw_ubuntu iptables -S
docker exec proxy_web iptables -S
docker exec backend_app iptables -S
docker exec lan_db iptables -S
docker inspect --format '{{.Name}}: {{.State.Health.Status}}' \
  fw_ubuntu proxy_web backend_app lan_db
```

Confirme as políticas `INPUT`/`OUTPUT` em `DROP` e as permissões limitadas às
origens, destinos e portas descritos acima.

## Teste de carga controlado

O script envia 3.000 requisições sequenciais para o serviço local. Execute
somente contra este laboratório:

```bash
python3 test/stress/stress_test.py
```

Para mudar o destino de teste:

```bash
TARGET_HOST=127.0.0.1 TARGET_PORT=80 \
  python3 test/stress/stress_test.py
```

## Monitoramento de integridade

Criar um manifesto e verificá-lo:

```bash
test_dir="$(mktemp -d)"
printf 'conteúdo inicial\n' > "$test_dir/config"
bash scripts/monitor_integridade.sh init "$test_dir/manifest" "$test_dir"
bash scripts/monitor_integridade.sh check "$test_dir/manifest"
rm -rf "$test_dir"
```

O comando `check` deve retornar código diferente de zero se um arquivo
monitorado for alterado, removido ou adicionado.

## Verificações rápidas

```bash
bash -n scripts/firewall.sh scripts/monitor_integridade.sh \
  docker/firewall/container-entrypoint.sh \
  docker/proxy/container-entrypoint.sh \
  docker/app/container-entrypoint.sh \
  docker/database/container-entrypoint.sh
git diff --check
docker compose config --quiet
```

## Limitações e cuidados

- As credenciais de desenvolvimento continuam definidas no Compose/Dockerfile;
  não use esses valores fora do laboratório.
- O certificado HTTPS é autoassinado e não é adequado para produção.
- O Compose conecta os containers em bridges compartilhadas; os filtros
  locais limitam os serviços, mas não fornecem inspeção central de todos os
  pacotes inter-container.
- `docker compose down` encerra e remove os containers e as redes do projeto.
- O teste de carga é sequencial e não equivale a um teste de estresse
  distribuído ou a uma avaliação de disponibilidade.
