#!/bin/bash
set -euo pipefail

# Fill missing bundled media without replacing files restored or uploaded by an operator.
cp -R -n /app/initial-media/. /app/backend/media/

gunicorn PhysicsDay.wsgi:application --bind 127.0.0.1:8000 \
    --workers 2 --timeout 60 --access-logfile - --error-logfile - &
django_pid=$!

HOSTNAME=127.0.0.1 PORT=3000 node /app/frontend/server.js &
next_pid=$!

nginx -c /etc/nginx/physicsday.conf -g 'daemon off;' &
nginx_pid=$!

shutdown() {
    trap '' TERM INT
    kill -QUIT "$nginx_pid" 2>/dev/null || true
    kill -TERM "$django_pid" "$next_pid" 2>/dev/null || true
    wait "$django_pid" "$next_pid" "$nginx_pid" 2>/dev/null || true
}

trap 'shutdown; exit 0' TERM INT
wait -n || true
shutdown
exit 1
