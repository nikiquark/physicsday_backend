# syntax=docker/dockerfile:1

FROM node:22-bookworm-slim AS frontend
WORKDIR /app/frontend
COPY frontend/package.json frontend/package-lock.json ./
RUN --mount=type=cache,target=/root/.npm npm ci
COPY frontend/ ./
ENV NEXT_TELEMETRY_DISABLED=1 \
    NEXT_PUBLIC_API_BASE_URL=/api \
    API_URL_INTERNAL=http://127.0.0.1:8000/api
RUN npm run check && npm test && npm run build

FROM python:3.12-slim-bookworm
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    NODE_ENV=production \
    NEXT_TELEMETRY_DISABLED=1 \
    API_URL_INTERNAL=http://127.0.0.1:8000/api \
    TZ=Asia/Novosibirsk

RUN apt-get update \
    && apt-get install -y --no-install-recommends libstdc++6 nginx-light tini tzdata \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 10001 physicsday \
    && useradd --uid 10001 --gid 10001 --create-home physicsday

WORKDIR /app/backend
COPY backend/requirements.txt ./
RUN --mount=type=cache,target=/root/.cache/pip pip install -r requirements.txt
COPY backend/ ./
RUN mv media /app/initial-media \
    && install -d -o physicsday -g physicsday media \
    && DJANGO_SECRET_KEY=build-only-not-a-secret python manage.py collectstatic --noinput

COPY --from=frontend /usr/local/bin/node /usr/local/bin/node
COPY --from=frontend --chown=10001:10001 /app/frontend/.next/standalone /app/frontend
COPY --from=frontend /app/frontend/.next/static /app/frontend/.next/static
COPY --from=frontend /app/frontend/public /app/frontend/public
RUN install -d -o physicsday -g physicsday /app/frontend/.next/cache

COPY docker/physicsday.conf /etc/nginx/physicsday.conf
COPY --chmod=755 docker/start-web.sh /usr/local/bin/start-web

ENV HOME=/home/physicsday
USER 10001:10001
RUN nginx -t -c /etc/nginx/physicsday.conf
EXPOSE 8080
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["start-web"]
