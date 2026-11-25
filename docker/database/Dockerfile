FROM postgres:15-alpine

RUN apk add --no-cache iptables

COPY container-entrypoint.sh /usr/local/sbin/container-entrypoint
RUN chmod 755 /usr/local/sbin/container-entrypoint

ENTRYPOINT ["/usr/local/sbin/container-entrypoint"]
CMD ["postgres"]
