#!/usr/bin/env bash
# Runs the blocks of unraid/INSTALL.md, exactly as written, on a throwaway Linux machine with Docker.
# Real: Docker, Compose, the public image, two mounted disks. Stand-in: Tailscale (tests/tailscale-stand-in.mjs).
# Never run this on a real Unraid server: it makes and removes /mnt/cache and /mnt/user.
set -euo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "only for a GitHub test machine"; exit 1; }
[ "$(id -u)" = 0 ] || exec sudo -E "PATH=$PATH" "$0" "$@"
cd "$(dirname "$0")/.."; ROOT=$PWD W=$(mktemp -d); export DOCKER_CONFIG="${DOCKER_CONFIG:-$W/docker}" STANDIN="$W/ts"; mkdir -p "$STANDIN" "$W/bin"
mkdir -p "$W/docker"; [ ! -d /home/runner/.docker/cli-plugins ] || cp -r /home/runner/.docker/cli-plugins "$W/docker/"
fail() { echo "::error::$*"; docker logs NoteNest 2>&1 | grep -v 'Setup code' | tail -20 || true; exit 1; }
block() { awk -v b="\`\`\`bash $1" '$0==b{on=1;next} /^```/{on=0} on' unraid/INSTALL.md > "$W/$1.sh"; [ -s "$W/$1.sh" ] || fail "no block $1"; (cd unraid && bash -eu -o pipefail "$W/$1.sh"); }
refuses() { local out; if out=$(block check 2>&1); then fail "the check should stop: $2"; fi; grep -q "STOP: .*$1" <<< "$out" || fail "expected '$1', got: $out"; echo "ok  the check stops: $2"; }

echo "--- the three files agree"
node - <<'JS'
const fs = require("fs"), { execFileSync } = require("child_process"), assert = require("assert");
const m = JSON.parse(fs.readFileSync("unraid/manifest.json", "utf8")), xml = fs.readFileSync("notenest-unraid.xml", "utf8");
const c = JSON.parse(execFileSync("docker", ["compose", "-f", "unraid/compose.yaml", "config", "--format", "json"], { encoding: "utf8" })), s = c.services.notenest;
assert.match(m.image, /^ghcr\.io\/zeecreations\/notenest@sha256:[0-9a-f]{64}$/); assert.equal(s.image, m.image); assert(xml.includes(`<Repository>${m.image}</Repository>`));
assert.deepEqual(s.ports.map((p) => [p.host_ip, +p.published, p.target]), m.ports.map((p) => [p.host, p.port, p.container])); assert(xml.includes("-p 127.0.0.1:8787:8787") && !xml.includes('Type="Port"'));
assert.deepEqual(s.volumes.map((v) => [v.source, v.target]), m.folders.map((f) => [f.host, f.container])); for (const f of m.folders) assert(xml.includes(`>${f.host}</Config>`));
assert.equal(s.user, m.user); assert.equal(s.restart, m.restart); assert.equal(+s.mem_limit, 2 ** 30); assert.equal(+s.cpus, m.limits.cpus); assert.equal(s.pids_limit, m.limits.pids); assert.equal(m.health.expect.version, m.version);
assert(!s.privileged && !s.network_mode && !s.cap_add && s.read_only && s.cap_drop.includes("ALL")); console.log("ok ", m.version, m.image);
JS

cp tests/tailscale-stand-in.mjs "$W/bin/tailscale"; chmod +x "$W/bin/tailscale"; export PATH="$W/bin:$PATH" CURL_CA_BUNDLE="$STANDIN/cert.pem"
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=unraid.test.ts.net -addext "subjectAltName=DNS:unraid.test.ts.net" -keyout "$STANDIN/key.pem" -out "$STANDIN/cert.pem" 2> /dev/null
echo "127.0.0.1 unraid.test.ts.net" >> /etc/hosts
mkdir -p /mnt/cache /mnt/user

echo "--- what the check refuses"
refuses "no pool named cache" "/mnt/cache is only memory"
for d in cache user; do truncate -s 6G "$W/$d.img"; mkfs.ext4 -q "$W/$d.img"; mount -o loop "$W/$d.img" "/mnt/$d"; done
echo off > "$STANDIN/https"; refuses "HTTPS Certificates are off" "Tailscale has no certificates"; rm "$STANDIN/https"
echo out > "$STANDIN/state"; refuses "not signed in" "Tailscale is signed out"; rm "$STANDIN/state"
mkdir -p /mnt/user/notes; echo hi > /mnt/user/notes/mine.md; refuses "already holds files" "the notes folder is in use"; rm -r /mnt/user/notes
node -e 'require("net").createServer().listen(8787)' & P=$!; for _ in 1 2 3 4 5 6; do sleep .5; [ -z "$(ss -Hltn 'sport = :8787')" ] || break; done; refuses "port 8787 is in use" "the port is taken"; kill $P; wait $P 2> /dev/null || true

echo "--- the sheet, start to finish"
block check; block install; block verify
refuses "already there" "NoteNest is installed"

echo "--- what the owner does, then a restart"
A=https://unraid.test.ts.net:8443
CODE=$(cat /mnt/cache/appdata/notenest/setup-token.txt); echo "::add-mask::$CODE"
curl -fsS -c "$W/jar" -H "origin: $A" -H 'content-type: application/json' -d "$(jq -n --arg c "$CODE" '{code:$c,name:"Test"}')" "$A/api/setup" > /dev/null; echo "ok  the setup code works"
[ ! -e /mnt/cache/appdata/notenest/setup-token.txt ] || fail "the setup code file is still there"
api() { curl -fsS -b "$W/jar" -H "origin: $A" "$@"; }
printf '%s' '---
title: Sample
---
A sample note.' > /mnt/user/notes/Sample.md; chown 99:100 /mnt/user/notes/Sample.md
for _ in $(seq 60); do api "$A/api/notes" | grep -q Sample && break; sleep 1; done; api "$A/api/notes" | grep -q Sample || fail "the note did not show up"
head -c 100000000 /dev/urandom > "$W/big.bin"; H=$(sha256sum "$W/big.bin" | cut -d' ' -f1)
api -X PUT -T "$W/big.bin" "$A/api/attachments/$H?ext=bin" > /dev/null; echo "ok  a note and a 100 MB file are in, using $(docker stats --no-stream --format '{{.MemUsage}}' NoteNest)"
F=/mnt/cache/appdata/.stacks/notenest/compose.yaml; docker compose -f "$F" down -t 30 2> /dev/null; docker compose -f "$F" up -d --wait 2> /dev/null
api "$A/api/notes" | grep -q Sample || fail "the note or the sign-in is gone"
[ "$(api "$A/api/attachments/$H?ext=bin" | sha256sum | cut -d' ' -f1)" = "$H" ] || fail "the file changed"; echo "ok  the sign-in, the note and the file are still there with a new container"
IP=$(hostname -I | cut -d' ' -f1); ! curl -sS --max-time 5 -H 'x-forwarded-proto: https' "http://$IP:8787/api/health" 2> /dev/null || fail "reachable at $IP"; echo "ok  nothing answers at the machine's network address"
[ "$(docker inspect NoteNest --format '{{.State.OOMKilled}} {{.RestartCount}}')" = "false 0" ] || fail "it ran out of memory or restarted"

echo "--- undo"
block undo; [ -s /mnt/user/notes/Sample.md ] || fail "undo touched the notes"
[ -n "$(find /mnt/cache/appdata/.removed -name state.db)" ] || fail "undo lost the databases"; ! tailscale serve status | grep -q 8443 || fail "the address is still there"
rm -r /mnt/user/notes; block check; echo "ok  the server is as it was, and the notes and databases were kept"
