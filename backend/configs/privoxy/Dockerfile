FROM alpine:3.19

RUN apk add --no-cache privoxy curl && \
    mkdir -p /var/log/privoxy && \
    chown -R privoxy:privoxy /var/log/privoxy /etc/privoxy

COPY config /etc/privoxy/config

USER privoxy
EXPOSE 8118

ENTRYPOINT ["privoxy", "--no-daemon", "/etc/privoxy/config"]
