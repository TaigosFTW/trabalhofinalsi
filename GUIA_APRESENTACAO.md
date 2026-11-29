# Guia de Apresentação e Entregáveis — Trabalho Final de Segurança da Informação

> **Segmento:** E-commerce / Marketplace de Alta Demanda  
> **Pilares:** Tríade CID (Confidencialidade, Integridade, Disponibilidade) + Princípio do Menor Privilégio

---

## 1. Checklist dos Entregáveis da Equipe

### Relatório Técnico Unificado (PDF)
- [x] Justificativa da arquitetura baseada no segmento de E-commerce e na literatura (Seção 2 abaixo)
- [x] Diagrama detalhado da topologia de rede do laboratório (Seção 3 abaixo)
- [x] Detalhamento técnico de cada regra `iptables` e parâmetros do `sshd_config` (Seção 4 abaixo)

### Pacote de Scripts e Evidências Práticas
- [x] `scripts/firewall.sh` funcional e comentado
- [x] `scripts/monitor_integridade.sh` (verificação SHA-256 + checagem do firewall)
- [ ] Arquivo de exportação da chave pública GPG do grupo (`.pub.asc`) — *comandos na Seção 5*
- [ ] **Evidência 1:** Execução do `nmap` **antes** e **depois** do firewall — *comandos na Seção 5*
- [ ] **Evidência 2:** Tentativa bloqueada de **SSH como `root`** — *comandos na Seção 5*
- [ ] **Evidência 3:** **Decifragem do arquivo GPG** com `Good signature` — *comandos na Seção 5*
- [ ] **Evidência 4:** **Detecção automática de alteração via SHA-256** — *comandos na Seção 5*

---

## 2. Justificativa da Arquitetura (Base para o Relatório e Fala Inicial)

### Por que esta arquitetura para um E-commerce / Marketplace?
Um e-commerce de alta demanda precisa equilibrar **segurança rigorosa dos dados de clientes/pedidos** com **alta disponibilidade** para absorver picos de acesso (como datas promocionais). Por isso adotamos uma arquitetura em camadas com **duas redes isoladas (sem DMZ artificial)**, onde toda a tratativa de borda fica concentrada no firewall e o banco de dados fica fisicamente/logicamente isolado:

- **Confidencialidade:**
  - Firewall `fw_ubuntu` com política padrão **`DROP`** (*Default Deny*) como único ponto de entrada.
  - Banco PostgreSQL (`lan_db`) em rede exclusiva (`10.0.50.0/24`) com **`internal: true`** (sem *default gateway* — impossível exfiltrar dados diretamente para a Internet).
  - Nem o firewall nem o proxy possuem interface na `lan_db`.
  - Troca de credenciais entre administradores protegida por **GPG (criptografia assimétrica)**.
- **Integridade:**
  - Monitoramento de integridade via **SHA-256** (`monitor_integridade.sh`) sobre arquivos críticos (`/home/devops/scripts/firewall.sh`, `/etc/ssh/sshd_config`, `/etc/environment`, `/etc/passwd`) + verificação das políticas `DROP`.
  - Assinatura digital de chaves e arquivos sensíveis via **GPG** (*Web of Trust*).
- **Disponibilidade:**
  - Proxy reverso **Nginx (`lan_proxy`)** na frente da aplicação PHP/Apache, com **`limit_req_zone`** calibrado para **CGNAT (4G/5G) e NAT corporativo** (protege contra picos abusivos com HTTP `429` sem bloquear clientes legítimos).
  - Limites de CPU/memória e `restart_policy: on-failure` nos containers, validados com teste de carga (`stress_test.py`).

### Vetores de Ataque Específicos do Segmento (NIC.br / CERT.br + Relatórios Globais)
1. **Exploração de Aplicações Web Expostas + Movimentação Lateral para Exfiltração de Dados:**
   - *Referências:* **Verizon DBIR (seção Retail)**, **CrowdStrike Global Threat Report** (*breakout time* cada vez menor) e **CERT.br / NIC.br** (*Recomendações para Servidores Web*).
   - *Mitigação no projeto:* isolamento da rede `lan_db` (`internal: true`), aplicação com duas placas virtuais (`eth0` web / `eth1` banco), `NET_ADMIN` restrito apenas ao `fw_ubuntu` e detecção pós-exploração via SHA-256.
2. **Força Bruta / Abuso de Credenciais Administrativas (SSH) e Picos de Tráfego (DDoS/Bots):**
   - *Referências:* **NIC.br / CERT.br** (*Cartilha de Segurança para Internet — Comércio via Internet e Autenticação*) e **CrowdStrike Global Threat Report** (*Identity-Based Attacks*).
   - *Mitigação no projeto:* SSH na porta `2222`, `PermitRootLogin no`, bloqueio anti brute-force no `iptables` (`recent`: 5 tentativas/60s → `DROP`), filtro por `ADMIN_SRC` e `limit_req_zone` no Nginx.

---

## 3. Diagrama da Topologia de Rede e Fluxo de Compra

```mermaid
flowchart TD
    Cliente["Cliente (Navegador / App)<br/>Internet"]

    subgraph FW["Container: fw_ubuntu (Firewall / NAT)"]
        IPT["iptables (Default DROP)<br/>Portas: 80, 443, 2222 (SSH Admin)<br/>eth0 (lan): 192.168.10.254<br/>SEM acesso a lan_db"]
    end

    subgraph REDE_LAN["Rede: lan (192.168.10.0/24 - Classe C)"]
        PROXY["Container: lan_proxy (Nginx)<br/>1 Placa Virtual - eth0: 192.168.10.10<br/>Rate Limit CGNAT (50r/s vitrine | 10r/s login/checkout)"]
        APP_ETH0["Container: lan_app (PHP 8 + Apache)<br/>Placa 1 (eth0): 192.168.10.5"]
    end

    subgraph REDE_DB["Rede Isolada: lan_db (10.0.50.0/24 - internal: true)"]
        APP_ETH1["Container: lan_app (Mesmo Container)<br/>Placa 2 (eth1): 10.0.50.5"]
        DB["Container: lan_db (PostgreSQL 15)<br/>1 Placa Virtual - eth0: 10.0.50.10 (TCP 5432)<br/>SEM default gateway (Zero Exfiltracao)"]
    end

    Cliente -->|"1. HTTP/HTTPS (80/443)"| IPT
    IPT -->|"2. DNAT + MASQUERADE -> 192.168.10.10"| PROXY
    PROXY -->|"3. proxy_pass -> 192.168.10.5:80"| APP_ETH0
    APP_ETH0 -.->|"Processamento interno PHP"| APP_ETH1
    APP_ETH1 -->|"4. SQL TCP 5432"| DB
    DB -->|"5. Resposta SQL"| APP_ETH1
    APP_ETH0 -->|"6. HTTP 200"| PROXY
    PROXY -->|"7. HTTP 200"| IPT
    IPT -->|"8. Resposta (ESTABLISHED)"| Cliente
```

### Tabela de Endereçamento IP
| Rede | Sub-rede | Container | Interface | IP Fixo | Papel |
|---|---|---|---|---|---|
| `lan` | `192.168.10.0/24` | `fw_ubuntu` | `eth0` | `192.168.10.254` | Firewall/NAT (única entrada externa; `.254` por convenção de gateway) |
| `lan` | `192.168.10.0/24` | `lan_proxy` | `eth0` | `192.168.10.10` | Proxy reverso Nginx com `limit_req_zone` |
| `lan` | `192.168.10.0/24` | `lan_app` | `eth0` | `192.168.10.5` | Placa web da aplicação (fala apenas com o proxy) |
| `lan_db` (`internal: true`) | `10.0.50.0/24` | `lan_app` | `eth1` | `10.0.50.5` | Placa exclusiva para acesso ao banco |
| `lan_db` (`internal: true`) | `10.0.50.0/24` | `lan_db` | `eth0` | `10.0.50.10` | PostgreSQL 15 isolado (sem rota para Internet) |

### Fluxo de uma Compra (`POST /checkout`) — Fala de 30 segundos
1. Cliente envia `POST /checkout` → entra pelo `fw_ubuntu` (porta 80/443), que valida `INVALID` e faz **DNAT** para `192.168.10.10`.
2. `lan_proxy` (Nginx) aplica o limite de taxa (`sensivel_limit`: 10r/s + burst 20) e repassa para `192.168.10.5:80`.
3. `lan_app` recebe pela `eth0`, processa o pedido em PHP e abre conexão SQL para `10.0.50.10:5432` saindo pela **segunda placa (`eth1`)**.
4. `lan_db` grava o pedido e devolve a confirmação pelo caminho inverso, liberado no firewall via `ESTABLISHED,RELATED`.

---

## 4. Detalhamento Técnico para o Relatório PDF

### A. Regras de `iptables` (`scripts/firewall.sh`)

| Etapa | Regra / Comando | Função e Justificativa de Segurança |
|---|---|---|
| Limpeza | `iptables -F`, `-X`, `-t nat -F`, `-t nat -X` | Remove regras residuais nas tabelas `filter` e `nat` antes de aplicar a política. |
| Default Deny | `-P INPUT DROP`, `-P OUTPUT DROP`, `-P FORWARD DROP` | **Princípio do Menor Privilégio:** tudo é bloqueado por padrão; só passa o que for explicitamente liberado. |
| Loopback | `-A INPUT -i lo -j ACCEPT` e `-A OUTPUT -o lo -j ACCEPT` | Permite comunicação interna do próprio container (`127.0.0.1`). |
| Anti pacotes corrompidos | `-A INPUT/FORWARD -m conntrack --ctstate INVALID -j DROP` | Descarta pacotes malformados ou fora de sequência usados em scans/evasão. |
| Firewall Stateful | `-A INPUT/OUTPUT/FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT` | Libera automaticamente respostas de conexões já autorizadas. |
| Anti Brute-Force SSH | `-A INPUT -p tcp --dport 2222 -m conntrack --ctstate NEW -m recent --name SSH --set` e `--update --seconds 60 --hitcount 5 -j DROP` | **Vem ANTES do ACCEPT!** Bloqueia qualquer IP que faça 5 ou mais novas tentativas SSH em 60s. |
| SSH restrito | `-A INPUT -p tcp -s "${ADMIN_SRC}" --dport 2222 -m conntrack --ctstate NEW -j ACCEPT` | Libera gestão SSH apenas para o IP autorizado (`ADMIN_SRC`). |
| Redirecionamento Web (NAT) | `-t nat -A PREROUTING -p tcp -m multiport --dports 80,443 -j DNAT --to-destination 192.168.10.10` + `POSTROUTING ... -j MASQUERADE` | Encaminha o tráfego web externo recebido no firewall diretamente ao Nginx (`lan_proxy`) e garante o retorno pelo firewall. |
| Forward restrito | `-A FORWARD -d 192.168.10.10 -p tcp --dports 80,443 ... ACCEPT` e `-s 192.168.10.10 -d 192.168.10.5 ... ACCEPT` | Permite apenas o fluxo externo → proxy e proxy → app (impede movimentação lateral). |
| Logs com rate-limit | `-A INPUT/OUTPUT/FORWARD -m limit --limit 5/min --limit-burst 10 -j LOG` | Registra tentativas bloqueadas para auditoria sem risco de lotar o disco (*log flooding*). |

### B. Parâmetros do `sshd_config` (`Dockerfile`)

| Parâmetro | Valor Configurado | Justificativa |
|---|---|---|
| `Port` | `2222` (alterado da padrão `22`) | Reduz ruído de varreduras automatizadas e bots que miram a porta 22. |
| `PermitRootLogin` | `no` | Impede login remoto direto como `root`; obriga uso do usuário `devops` com `sudo` (rastreabilidade e menor privilégio). |
| `AllowUsers` | `devops` | Lista branca estrita: apenas o usuário `devops` pode autenticar via SSH; todas as demais contas do sistema são bloqueadas. |
| Usuário administrativo | `devops` (grupo `sudo`) | Separação de privilégios; em produção, substituir senha fixa por autenticação exclusiva via chave SSH (`PasswordAuthentication no`). |

---

## 5. Roteiro Prático para Coletar as 4 Evidências Obrigatórias (Prints/Logs)

### Evidência 1 — Nmap ANTES e DEPOIS do Firewall
Execute dentro do container `fw_ubuntu` (ou a partir de outro container na rede `lan`):

```powershell
# 1. ANTES do firewall (limpar regras temporariamente para tirar o print sem proteção)
docker exec fw_ubuntu bash -c "iptables -P INPUT ACCEPT && iptables -F INPUT"
docker run --rm --network trabalhofinalsi_lan --entrypoint nmap trabalhofinalsi-firewall_ubuntu -Pn -p 22,80,443,2222,5432 192.168.10.254
# -> Tire print: porta 2222 aparece OPEN e 22/5432 aparecem CLOSED (sem filtro).

# 2. DEPOIS do firewall (reaplicar o firewall.sh e escanear de fora do fw_ubuntu)
docker exec fw_ubuntu /home/devops/scripts/firewall.sh
docker run --rm --network trabalhofinalsi_lan --entrypoint nmap trabalhofinalsi-firewall_ubuntu -Pn -p 22,80,443,2222,5432 192.168.10.254
# -> Tire print: porta 80 aparece OPEN (DNAT para lan_proxy) e 22, 2222, 5432 aparecem FILTERED (DROP)!
```

### Evidência 2 — Tentativa Bloqueada de SSH como `root`
Para demonstrar o **`PermitRootLogin no`** funcionando (e não só o bloqueio de IP do firewall), libere temporariamente o `127.0.0.1` ou teste via `localhost` dentro do próprio `fw_ubuntu` (onde loopback `lo` é aceito):

```powershell
# Dentro do fw_ubuntu, tentar logar como root na porta 2222 via loopback:
docker exec -it fw_ubuntu ssh -o StrictHostKeyChecking=no -p 2222 root@127.0.0.1
# Digite qualquer senha -> vai dar "Permission denied, please try again." (bloqueado por PermitRootLogin no!)
# -> Tire print da recusa do login root!

# Bônus: mostrar também o bloqueio de IP externo no firewall (contadores DROP):
docker exec fw_ubuntu iptables -L INPUT -v -n
```

### Evidência 3 — Exportação da Chave Pública GPG + Decifragem
(Com os cofres `/tmp/gpg-admin1` e `/tmp/gpg-admin2` já criados no `fw_ubuntu`):

```powershell
# Copiar a chave pública exportada para entregar no pacote do trabalho:
docker cp fw_ubuntu:/tmp/david.pub.asc ./david.pub.asc
docker cp fw_ubuntu:/tmp/tiago.pub.asc ./tiago.pub.asc

# Mostrar o arquivo cifrado (Confidencialidade) e a decifragem com Good signature (Integridade/Autenticidade):
docker exec fw_ubuntu cat /tmp/credenciais.env.asc
docker exec -it fw_ubuntu bash -c "GNUPGHOME=/tmp/gpg-admin2 gpg --decrypt /tmp/credenciais.env.asc"
# -> Tire print mostrando o bloco PGP MESSAGE e a linha:
#    gpg: Good signature from "david <davidChave@gmail.com>" [full]
```

### Evidência 4 — Detecção Automática de Alteração via Hash SHA-256
```powershell
# 1. Criar linha de base e validar OK
docker exec fw_ubuntu /home/devops/scripts/monitor_integridade.sh init
docker exec fw_ubuntu /home/devops/scripts/monitor_integridade.sh check

# 2. Simular invasão (alterar 1 linha em /etc/environment) e rodar check
docker exec fw_ubuntu bash -c "cp /etc/environment /tmp/env.bak && echo 'HACK=1' >> /etc/environment"
docker exec fw_ubuntu /home/devops/scripts/monitor_integridade.sh check
# -> Tire print mostrando: /etc/environment: FAILED e "ALERTA: Alteracao detectada em arquivo critico!"

# 3. Restaurar o arquivo e exibir o log completo
docker exec fw_ubuntu bash -c "mv /tmp/env.bak /etc/environment"
docker exec fw_ubuntu /home/devops/scripts/monitor_integridade.sh check
docker exec fw_ubuntu cat /var/log/integridade.log
```

---

## 6. Perguntas Difíceis do Professor (e Respostas na Ponta da Língua!)

| Pergunta que o professor pode fazer | Como responder com segurança |
|---|---|
| **"Por que vocês NÃO usaram DMZ?"** | *"Porque toda a filtragem perimetral está concentrada na entrada do firewall, sem políticas diferenciadas para uma zona intermediária separada. Optamos por uma rede `lan` (`192.168.10.0/24`) para firewall/proxy/eth0 da aplicação e uma rede isolada `lan_db` (`10.0.50.0/24`, `internal: true`) exclusiva para a `eth1` da aplicação e o PostgreSQL."* |
| **"Por que o `fw_ubuntu` não está na `lan_db` e por que só ele tem `NET_ADMIN`?"** | *"Pelo **Princípio do Menor Privilégio**. Se o firewall, proxy ou app forem comprometidos, `lan_proxy`/`lan_app`/`lan_db` não têm `NET_ADMIN` para alterar rotas ou `iptables`. E deixando o `fw_ubuntu` fora da `lan_db`, nem o firewall tem caminho de rede até o banco."* |
| **"De quem é esse IP `203.0.113.45/32` no `ADMIN_SRC`?"** | *"É um IP reservado para documentação e laboratórios pela **RFC 5737 (`TEST-NET-3`)**. Em produção, substituímos pelo IP público fixo da VPN corporativa ou estação do administrador."* |
| **"Por que a regra `recent` do SSH vem antes do `ACCEPT`?"** | *"Porque o `iptables` avalia as regras de cima para baixo (first-match). Se o `ACCEPT` viesse antes, o pacote seria aceito antes de passar pelo bloqueio de força bruta."* |
| **"Por que precisa rodar `init` antes do `check` no monitor de integridade?"** | *"O `init` cria a **linha de base (gabarito)** com os hashes SHA-256 originais dos arquivos confiáveis. Como o hash só detecta alteração por comparação, o `check` recalcula os hashes atuais e compara com a linha de base."* |
| **"Por que o `limit_req_zone` no Nginx usa `50r/s` na vitrine e `10r/s` no checkout?"** | *"Para respeitar cenários reais de **CGNAT (operadoras 4G/5G)** e **Wi-Fi corporativo**, onde vários clientes legítimos compartilham o mesmo IP público. A vitrine fica folgada (evitando falsos positivos) e `/login` e `/checkout` ficam mais rígidos contra bots, retornando HTTP `429`."* |
| **"Como vocês impedem exfiltração de dados de cartão?"** | *"Em duas camadas: na **rede**, `lan_db` tem `internal: true` (sem *default gateway*, o banco não acessa a Internet) e o firewall usa `OUTPUT DROP`. Na **regra de negócio (PCI-DSS / NIC.br)**, nunca armazenamos número/CVV no banco próprio — usamos tokenização via gateway certificado."* |
| **"Por que vocês criaram as chaves GPG em `/tmp` na demonstração?"** | *"Apenas no laboratório para simular dois administradores isolados no mesmo container sem sujar `/home/devops/scripts`. Em produção, **nunca** se usa `/tmp` (permissão `1777`); as chaves ficam em `~/.gnupg` com permissão `700` e o arquivo em texto puro é apagado após gerar o `.asc`."* |
| **"O `lan_app` funciona como roteador entre `lan` e `lan_db`?"** | *"Não — ele mantém `ip_forward=0` (é um **dual-homed host**, não um roteador). A conexão HTTP termina na `eth0` e o próprio PHP abre uma nova conexão TCP pela `eth1` direto na bridge `lan_db`. Pacotes do proxy jamais são roteados para o banco."* |
| **"E o gateway padrão (`192.168.10.1`) de `lan_proxy` e `lan_app` na rede `lan`?"** | *"É uma limitação de laboratório do Docker bridge (para o `fw_ubuntu` publicar as portas `80/443/2222` no host). O ativo mais crítico (`lan_db`) já foi blindado com `internal: true` (zero gateway). Em **produção real** (VPC/Cloud ou switches físicos), isso não ocorre: as *Route Tables* das sub-redes privadas não apontam para a Internet e forçam 100% do *egress* a passar pelo firewall. Como melhoria futura no lab, basta criar uma rede de borda separada só para o `fw_ubuntu` e marcar também a `lan` com `internal: true`."* |
