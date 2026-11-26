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
    nginx \
    curl \
    openssl \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir /var/run/sshd
RUN sed -i 's/#Port 22/Port 2222/' /etc/ssh/sshd_config
RUN sed -i 's/#PermitRootLogin prohibit-password/PermitRootLogin no/' /etc/ssh/sshd_config

RUN useradd -m -s /bin/bash devops && echo "devops:ecommerce2026" | chpasswd
RUN usermod -aG sudo devops

COPY scripts/ /home/devops/scripts/
COPY docker/firewall/nginx.conf /etc/nginx/conf.d/default.conf
COPY docker/firewall/container-entrypoint.sh /usr/local/sbin/container-entrypoint
RUN chmod 755 /home/devops/scripts/*.sh /usr/local/sbin/container-entrypoint \
    && chown -R root:root /home/devops/scripts \
    && rm -f /etc/nginx/sites-enabled/default \
    && mkdir -p /run/nginx

ENTRYPOINT ["/usr/local/sbin/container-entrypoint"]
CMD ["/usr/sbin/sshd", "-D"]