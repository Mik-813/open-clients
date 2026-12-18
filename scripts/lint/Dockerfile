FROM alpine:3.21
RUN apk add --no-cache bash shellcheck lua5.4 nodejs python3 jq \
  && ln -sf /usr/bin/lua5.4 /usr/local/bin/lua \
  && ln -sf /usr/bin/luac5.4 /usr/local/bin/luac
WORKDIR /work/repo
