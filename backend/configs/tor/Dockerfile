FROM alpine:3.19

RUN apk add --no-cache tor curl netcat-openbsd && \
    mkdir -p /var/lib/tor /var/log/tor && \
    chown -R tor:tor /var/lib/tor /var/log/tor

COPY torrc /etc/tor/torrc

USER tor
EXPOSE 9050 9051 5353

ENTRYPOINT ["tor", "-f", "/etc/tor/torrc"]
