FROM node:24.20.0-bookworm-slim AS build

WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --include=dev --no-audit --no-fund
COPY tsconfig.json index.html ./
COPY scripts/build.ts ./scripts/build.ts
COPY src/ ./src/
COPY public/ ./public/
RUN npm run build

FROM ghcr.io/nginx/nginx-unprivileged:stable-alpine

USER 0:0
# Incluye las correcciones de seguridad de BusyBox y zlib de Alpine.
RUN apk add --no-cache 'busybox>=1.37.0-r32' 'busybox-binsh>=1.37.0-r32' \
    'ssl_client>=1.37.0-r32' 'zlib>=1.4-r0'
USER 101:101

ENV WEB_PORT=8080 \
    EVENTS_PORT=3002 \
    ORDERS_PORT=3003 \
    TICKETS_PORT=3005 \
    CHECKIN_PORT=3007 \
    WEB_DIST=/app/dist \
    NGINX_ENVSUBST_OUTPUT_DIR=/tmp \
    NGINX_ENVSUBST_FILTER="^(WEB|AUTH|EVENTS|ORDERS|TICKETS|CHECKIN)_(HOST|PORT)$|^WEB_DIST$"

COPY --from=build /app/dist/ /app/dist/
COPY --chmod=755 nginx/19-entradasya-defaults.envsh /docker-entrypoint.d/19-entradasya-defaults.envsh
COPY nginx/nginx.conf.template /etc/nginx/templates/entradasya.conf.template

EXPOSE 8080 8088
HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
    CMD ["sh", "-c", "exec wget -q -T 4 -O /dev/null \"http://127.0.0.1:${WEB_PORT}/health\""]

CMD ["nginx", "-p", "/tmp/", "-c", "/tmp/entradasya.conf"]
