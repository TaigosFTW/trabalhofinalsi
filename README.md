# Trabalho Final de Segurança da Informação

Laboratório Docker para demonstrar filtragem de tráfego entre serviços,
segmentação de redes e validações automatizadas de conectividade.

## Arquitetura

```text
Cliente
  │ HTTP :80 / HTTPS :443 (portas publicadas no host)
  ▼
firewall_ubuntu / fw_ubuntu
  │ HTTP :80
  ▼
proxy_web (192.168.10.10)
  │ HTTP :80
  ▼
backend_app (192.168.10.5 / 10.0.50.5)
  │ PostgreSQL :5432
  ▼
database / lan_db (10.0.50.10)
```

| Rede Docker | Sub-rede | Serviços conectados |
| --- | --- | --- |
| `lan` | `192.168.10.0/24` | Firewall, proxy e aplicação |
| `lan_db` | `10.0.50.0/24` | Firewall, aplicação e banco |

O firewall tem os endereços `192.168.10.254` em `lan` e `10.0.50.254` em
`lan_db`. O proxy e a aplicação compartilham a rede `lan`; a aplicação e o
banco compartilham `lan_db`. O tráfego entre serviços na mesma bridge Docker
não passa pelo firewall central. Por isso, os filtros locais nos containers
proxy, aplicação e banco restringem esses fluxos.

O firewall publica somente as portas HTTP `80` e HTTPS `443` do host. Ele
termina o TLS e encaminha as requisições ao proxy reverso por HTTP. O
certificado é autoassinado e gerado durante a inicialização, apenas para uso
no laboratório. Não há acesso SSH publicado ou configurado no firewall.

## Regras de acesso

- Firewall: entrada TCP nas portas `80/443`; saída HTTP somente para o proxy;
  política `FORWARD` em `DROP`.
- Proxy: aceita HTTP do firewall e inicia conexões HTTP para a aplicação.
- Aplicação: aceita HTTP do proxy e inicia conexões PostgreSQL somente para
  `10.0.50.10:5432`.
- Banco: aceita PostgreSQL somente da aplicação (`10.0.50.5`).
- As políticas locais `INPUT` e `OUTPUT` são `DROP` por padrão, permitindo
  loopback, conexões estabelecidas e os fluxos explicitamente autorizados.

Essas regras reduzem o acesso lateral dentro das bridges, mas não fazem do
firewall central um roteador para todo o tráfego entre serviços. As regras
locais nos containers são parte necessária da topologia atual.

## Estrutura do repositório

```text
.
├── Dockerfile
├── docker-compose.yml
├── docker/
│   ├── app/          # Aplicação PHP/Apache e filtro local
│   ├── database/     # PostgreSQL e filtro local
│   ├── firewall/     # Firewall de borda e proxy HTTP/HTTPS
│   └── proxy/        # Nginx reverso e filtro local
├── scripts/
│   └── firewall.sh
└── test/
    ├── stress/
    │   └── stress_test.py
    └── validation/
        ├── teste.bash
        ├── testes_estaticos_seguranca.sh
        └── testes_integracao_rede.sh
```

## Pré-requisitos

- Docker Engine e Docker Compose v2 (`docker compose`);
- Bash e Python 3 no host;
- `curl` no host para os testes HTTP/HTTPS;
- permissão para usar o Docker e executar containers com a capacidade
  `NET_ADMIN`.

## Construir e iniciar

Na raiz do repositório:

```bash
docker compose config --quiet
docker compose build
docker compose up -d
docker compose ps
```

Os testes de integração precisam que `proxy_web`, `backend_app` e `lan_db`
estejam em execução. Consulte o estado e os logs dos serviços com:

```bash
docker compose ps
docker compose logs --tail=100 firewall_ubuntu proxy_web backend_app database
```

Para encerrar e remover containers e redes:

```bash
docker compose down
```

## Verificação funcional

O endpoint HTTP deve responder com a página da aplicação:

```bash
curl -fsS http://localhost/ | grep -q "Loja de demonstração"
```

O certificado HTTPS é autoassinado. A opção `-k` ignora a validação de
confiança apenas neste teste de laboratório:

```bash
curl -kfsS https://localhost/ | grep -q "Loja de demonstração"
```

## Testes automatizados de segurança

### Testes estáticos

Não precisam dos containers em execução. Validam o Compose, as portas
publicadas, privilégios e capacidades configurados, montagem do socket Docker,
senha literal do PostgreSQL e sintaxe dos scripts Bash:

```bash
bash test/validation/testes_estaticos_seguranca.sh
```

No estado atual, esse teste sinaliza a senha literal de `POSTGRES_PASSWORD`
definida em `docker-compose.yml` e termina com falha até que ela seja
substituída por um mecanismo de configuração mais seguro.

### Testes de integração da rede

Execute depois de iniciar o laboratório. O script verifica que os fluxos
autorizados funcionam e que os demais são bloqueados. Para testar o acesso
não autorizado ao banco, cria um peer temporário na rede `lan_db` usando a
imagem local da aplicação; o container temporário é removido ao terminar.

```bash
bash test/validation/testes_integracao_rede.sh
```

São verificados estes fluxos:

- Permitidos: proxy → aplicação TCP `80`; aplicação → PostgreSQL TCP `5432`.
- Bloqueados: proxy → aplicação TCP `22` e `443`; aplicação → PostgreSQL TCP
  `5433` e `5434`; peer temporário → PostgreSQL TCP `5432`.

O teste termina com código diferente de zero quando uma expectativa não é
atendida ou quando os containers necessários não estão ativos.

### Validação da porta SSH

O teste abaixo verifica que a porta administrativa `2222` não está publicada
no Compose nem liberada no firewall ativo. Requer o container do firewall em
execução:

```bash
bash test/validation/teste.bash
```

### Inspeção manual

Para inspecionar as regras carregadas:

```bash
docker exec fw_ubuntu iptables -S
docker exec proxy_web iptables -S
docker exec backend_app iptables -S
docker exec lan_db iptables -S
docker inspect --format '{{.Name}}: {{.State.Health.Status}}' \
  fw_ubuntu proxy_web backend_app lan_db
```

## Teste de carga

O script envia 3.000 requisições sequenciais. Execute somente contra este
laboratório:

```bash
python3 test/stress/stress_test.py
```

Para definir explicitamente o destino:

```bash
TARGET_HOST=127.0.0.1 TARGET_PORT=80 \
  python3 test/stress/stress_test.py
```

Esse teste sequencial não equivale a um teste distribuído de estresse nem a
uma avaliação de disponibilidade.

## Limitações e cuidados

- `POSTGRES_PASSWORD` está definido com um valor literal no Compose; o teste
  estático detecta essa condição. As configurações atuais são somente para
  laboratório e não devem ser reutilizadas em produção.
- O certificado HTTPS é autoassinado e não é adequado para produção.
- O tráfego entre o proxy e a aplicação, e entre a aplicação e o banco, usa
  HTTP/TCP sem TLS dentro das redes Docker.
- Os containers usam `NET_ADMIN` para configurar seus filtros locais.
- As bridges compartilhadas não fornecem inspeção centralizada de todo o
  tráfego entre containers.
- O teste de integração valida fluxos específicos desta topologia; não é um
  teste de penetração abrangente.
