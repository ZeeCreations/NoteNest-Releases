#!/usr/bin/env bash
# Downloads the server image as anyone would, without signing in, and looks at what is really inside it:
# the official Node image, a step that only deletes files, and exactly the server files of the public release.
# Usage: image.sh 0.1.1   (changes nothing on GitHub)
set -euo pipefail
V=$1 IMAGE=ghcr.io/zeecreations/notenest REF="ghcr.io/zeecreations/notenest:$1" W=$(mktemp -d)
export DOCKER_CONFIG="$W/docker"; mkdir -p "$DOCKER_CONFIG"
fail() { echo "::error::$*"; exit 1; }

docker pull -q "$REF"; echo "ok  $REF downloads without a sign-in"
curl -fsSL "https://github.com/ZeeCreations/NoteNest-Releases/releases/download/v$V/notenest-server-$V.tar.gz" | tar -xz -C "$W"
C=$(docker create "$REF"); docker cp -q "$C:/app" "$W/app"; docker rm "$C" > /dev/null
diff -r "$W/server/app" "$W/app" || fail "the image's /app is not the release's"
echo "ok  /app is the public release's, file for file ($(find "$W/app" -type f | wc -l) files)"

# The base: the exact official Node image the build says it used, layer by layer.
docker buildx imagetools inspect "$REF" --format '{{json .Provenance}}' > "$W/provenance.json"
BASE=$(grep -oE 'node@sha256:[0-9a-f]{64}|node:22-alpine@sha256:[0-9a-f]{64}|"sha256": ?"[0-9a-f]{64}"' "$W/provenance.json" | grep -oE '[0-9a-f]{64}' | head -1)
[ -n "$BASE" ] || fail "the build record names no base image"
docker pull -q "node@sha256:$BASE" > /dev/null
layers() { docker image inspect "$1" --format '{{range .RootFS.Layers}}{{println .}}{{end}}' | sed '/^$/d'; }
layers "node@sha256:$BASE" > "$W/base"; layers "$REF" > "$W/all"; N=$(wc -l < "$W/base")
diff "$W/base" <(head -n "$N" "$W/all") || fail "the first layers are not the official Node image"
[ $(($(wc -l < "$W/all") - N)) = 2 ] || fail "expected two layers on top of Node, found $(($(wc -l < "$W/all") - N))"
echo "ok  the first $N layers are the official Node image sha256:${BASE:0:12}"

# The two layers on top, from the image file itself: one only removes npm and yarn, one adds /app.
docker save "$REF" | tar -x -C "$W" --one-top-level=saved
mapfile -t L < <(jq -r '.[0].Layers[]' "$W/saved/manifest.json")
tar -tvf "$W/saved/${L[N]}" > "$W/removed"; tar -tf "$W/saved/${L[N+1]}" > "$W/added"
grep '^-' "$W/removed" | grep -v '/\.wh\.' && fail "the clean-up layer holds files"
grep -vE '^app(/|$)' "$W/added" && fail "the last layer adds something outside /app"
echo "ok  on top of it: one layer that only deletes, one that only adds /app"

echo "--- build steps"; docker history --no-trunc --format '{{.CreatedBy}}' "$REF" | head -12 | cut -c1-260
echo "--- settings"; docker image inspect "$REF" --format '{{json .Config}}'
echo "--- build record"; jq -c . "$W/provenance.json" | cut -c1-6000

# Anything that looks like a key, a source map, or a personal address, in the added files, settings and build record.
docker image inspect "$REF" > "$W/inspect.json"
if grep -rlaE 'gh[pousr]_[A-Za-z0-9]{20}|github_pat_|AKIA[0-9A-Z]{16}|xox[abp]-|ntn_[A-Za-z0-9]{20}|sk-[A-Za-z0-9_-]{24}|BEGIN [A-Z ]*PRIVATE KEY|sourceMappingURL=|"sourcesContent"' "$W/app" "$W/inspect.json" "$W/provenance.json"; then fail "something that looks like a key or a source map"; fi
if grep -rnoaE '[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.(com|net|org|io|dev)\b|/Users/[a-z]+|/home/[a-z]+' "$W/app"; then fail "a personal address or path"; fi
echo "ok  no keys, source maps, e-mail addresses or home folders"

docker run -d --name notenest-pulled -p 8788:8787 "$REF" > /dev/null
for _ in $(seq 20); do curl -fsS "http://127.0.0.1:8788/api/health" 2> /dev/null && break; sleep 1; done; echo
curl -fsS "http://127.0.0.1:8788/api/health" | jq -e --arg v "$V" '.ok and .version == $v' > /dev/null || { docker logs notenest-pulled; fail "the downloaded server does not answer as $V"; }
docker rm -f notenest-pulled > /dev/null; echo "ok  the downloaded server starts and reports $V"
echo "$(docker buildx imagetools inspect "$REF" --format '{{json .Manifest.Digest}}') $V"; echo "$(docker buildx imagetools inspect "$IMAGE:latest" --format '{{json .Manifest.Digest}}') latest"
