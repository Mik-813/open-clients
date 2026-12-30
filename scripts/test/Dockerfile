FROM node:22-alpine
# qmltestrunner is taken out of the -dev package, which would add 1.7 GB.
RUN apk add --no-cache imagemagick lua5.4 python3 qt6-qtdeclarative \
  && ln -sf /usr/bin/lua5.4 /usr/local/bin/lua \
  && apk fetch --stdout qt6-qtdeclarative-dev | tar -xz -C / usr/lib/qt6/bin/qmltestrunner
WORKDIR /work/repo
