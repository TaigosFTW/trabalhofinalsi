# trabalhofinalsi


graph TD
    %% Zonas e Atores Externos
    subgraph EXTERNAL["🌐 Internet"]
        Client["📱 Clientes (HTTP/HTTPS)"]
        Attacker["⚠️ Atacante"]
    end

    %% Firewall Central (Zero Trust)
    subgraph FIREWALL["🛡️ Firewall & Roteador (Ubuntu/Iptables)"]
        FW["Cadeia FORWARD (DROP Padrão)"]
    end

    %% DMZ 1 (Web)
    subgraph DMZ_WEB["🧱 DMZ 1: Perimetral Web (192.168.10.0/24)"]
        Proxy["⚡ Proxy Reverso & Cache (Nginx)"]
    end

    %% DMZ 2 (Aplicação)
    subgraph DMZ_APP["⚙️ DMZ 2: Aplicação (192.168.20.0/24)"]
        App["🛍️ Servidor Web/Backend"]
    end

    %% LAN Banco de Dados (Isolada)
    subgraph LAN_DB["🔒 LAN BD: Isolada (10.0.50.0/24)"]
        DB[("🗄️ Banco de Dados (PostgreSQL/MySQL)")]
    end

    %% Fluxo Legítimo
    Client -->|1. Acesso 443| FW
    FW -->|2. Roteia para DMZ 1| Proxy
    Proxy -.->|3. Cache Hit (Performance)| Client
    Proxy -->|4. Cache Miss| FW
    FW -->|5. Roteia para DMZ 2| App
    App -->|6. Consulta Banco| FW
    FW -->|7. Libera Porta 5432| DB

    %% Bloqueios de Segurança
    Attacker -.-x|⛔ DROP: Port Scan| FW
    Proxy -.-x|⛔ BLOQUEADO: Tentativa DMZ 1 -> Banco| FW

    %% Cores para destacar segurança
    classDef firewall fill:#bbf,stroke:#333,stroke-width:2px;
    classDef dmz1 fill:#ffe6cc,stroke:#d79b00,stroke-width:2px;
    classDef dmz2 fill:#d5e8d4,stroke:#82b366,stroke-width:2px;
    classDef db fill:#f8cecc,stroke:#b85450,stroke-width:2px;
    
    class FW firewall;
    class Proxy dmz1;
    class App dmz2;
    class DB db;
