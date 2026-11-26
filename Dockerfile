FROM ubuntu:24.04

RUN apt-get update && apt-get install -y \
    iptables \
    iproute2 \
    iputils-ping \
    net-tools \
    nmap \
    gnupg \
    vim \
    nginx \
    curl \
    openssl \
    && rm -rf /var/lib/apt/lists/*

COPY scripts/ /home/devops/scripts/
COPY docker/firewall/nginx.conf /etc/nginx/conf.d/default.conf
COPY docker/firewall/container-entrypoint.sh /usr/local/sbin/container-entrypoint
RUN chmod 755 /home/devops/scripts/*.sh /usr/local/sbin/container-entrypoint \
    && chown -R root:root /home/devops/scripts \
    && rm -f /etc/nginx/sites-enabled/default \
    && mkdir -p /run/nginx

ENTRYPOINT ["/usr/local/sbin/container-entrypoint"]
#CMD ["/usr/sbin/sshd", "-D"]