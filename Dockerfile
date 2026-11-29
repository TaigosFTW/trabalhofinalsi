FROM ubuntu:24.04

RUN apt-get update && apt-get install -y \
    iptables \
    iproute2 \
    iputils-ping \
    net-tools \
    openssh-server \
    nmap \
    gnupg \
    sudo \
    vim \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir /var/run/sshd
RUN sed -i 's/#Port 22/Port 2222/' /etc/ssh/sshd_config
RUN sed -i 's/#PermitRootLogin prohibit-password/PermitRootLogin no/' /etc/ssh/sshd_config
RUN echo "AllowUsers devops" >> /etc/ssh/sshd_config

RUN useradd -m -s /bin/bash devops && echo "devops:ecommerce2026" | chpasswd
RUN usermod -aG sudo devops

COPY scripts/ /home/devops/scripts/
RUN chmod +x /home/devops/scripts/*.sh && chown -R devops:devops /home/devops/scripts/

# Aplica o firewall, gera a linha de base SHA-256 (init), agenda check automatico a cada 60s e inicia o SSH
CMD ["/bin/bash", "-c", "/home/devops/scripts/firewall.sh && /home/devops/scripts/monitor_integridade.sh init && (while true; do sleep 60; /home/devops/scripts/monitor_integridade.sh check >/dev/null 2>&1 || true; done) & exec /usr/sbin/sshd -D"]