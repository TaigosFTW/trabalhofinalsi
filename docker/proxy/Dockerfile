FROM nginx:alpine

RUN apk add --no-cache iptables curl

COPY default.conf /etc/nginx/conf.d/default.conf
COPY container-entrypoint.sh /usr/local/sbin/container-entrypoint
RUN chmod 755 /usr/local/sbin/container-entrypoint

ENTRYPOINT ["/usr/local/sbin/container-entrypoint"]
