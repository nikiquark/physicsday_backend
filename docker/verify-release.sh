#!/bin/bash
set -euo pipefail

image=${1:?Usage: verify-release.sh IMAGE [POSTGRES_IMAGE]}
postgres_image=${2:-postgres:17-alpine}
workdir=$(mktemp -d)
name="physicsday-check-${workdir##*.}"
database="$name-db"
web="$name-web"
media="$name-media"

cleanup() {
    docker rm -fv "$web" "$database" >/dev/null 2>&1 || true
    docker volume rm "$media" >/dev/null 2>&1 || true
    docker network rm "$name" >/dev/null 2>&1 || true
    rm -rf "$workdir"
}
trap cleanup EXIT
trap 'docker logs "$web" || true; docker logs "$database" || true' ERR

docker network create "$name" >/dev/null
docker volume create "$media" >/dev/null
docker run -d --name "$database" --network "$name" --network-alias db \
    -e POSTGRES_DB=physicsday -e POSTGRES_USER=physicsday -e POSTGRES_PASSWORD='test/password' \
    "$postgres_image" >/dev/null

for attempt in {1..30}; do
    if docker exec "$database" pg_isready -h 127.0.0.1 -U physicsday -d physicsday; then
        break
    fi
    if [[ "$attempt" == 30 ]]; then
        exit 1
    fi
    sleep 1
done

web_args=(
    --network "$name"
    --env DJANGO_SECRET_KEY=release-test-only
    --env DJANGO_ALLOWED_HOSTS=localhost,127.0.0.1
    --env DATABASE_URL=postgresql://physicsday:test%2Fpassword@db:5432/physicsday
    --volume "$media:/app/backend/media"
)

docker run --rm "${web_args[@]}" "$image" python manage.py test
docker run --rm "${web_args[@]}" "$image" python manage.py migrate --noinput
docker run --rm "${web_args[@]}" "$image" python manage.py seed
docker run -d --name "$web" -p 127.0.0.1::8080 "${web_args[@]}" "$image" >/dev/null

base_url="http://$(docker port "$web" 8080/tcp)"
curl --retry 20 --retry-connrefused --retry-all-errors --retry-delay 1 \
    --max-time 5 -fsS "$base_url/healthz/" -o "$workdir/health"
grep -Fx ok "$workdir/health"
curl --max-time 10 -fsS "$base_url/" -o "$workdir/home"
grep -Fq 'ФизФест' "$workdir/home"
curl --max-time 10 -fsS "$base_url/api/content/" -o "$workdir/content"
grep -Fq 'seed/program/institutes.jpg' "$workdir/content"
curl --max-time 10 -fsS "$base_url/admin/login/" -o /dev/null
curl --max-time 10 -fsS "$base_url/static/admin/css/base.css" -o /dev/null
curl --max-time 10 -fsS "$base_url/media/seed/program/institutes.jpg" -o /dev/null

docker stop "$database" >/dev/null
status=$(curl --max-time 10 -sS -o /dev/null -w '%{http_code}' "$base_url/healthz/")
[[ "$status" == 5* ]]
