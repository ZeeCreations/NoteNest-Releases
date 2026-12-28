#!/usr/bin/env bash
# Runs the blocks of unraid/INSTALL.md, exactly as written, on a throwaway Linux machine with Docker.
# Real: Docker, Compose, the public image, two mounted disks. Stand-in: Tailscale (tests/tailscale-stand-in.mjs).
# Never run this on a real Unraid server: it makes and removes /mnt/cache and /mnt/user.
set -euo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "only for a GitHub test machine"; exit 1; }
[ "$(id -u)" = 0 ] || exec sudo env "PATH=$PATH" GITHUB_ACTIONS=true "$0" "$@"
cd "$(dirname "$0")/.."; ROOT=$PWD W=$(mktemp -d); export DOCKER_CONFIG="${DOCKER_CONFIG:-$W/docker}" STANDIN="$W/ts"; mkdir -p "$STANDIN" "$W/bin"
mkdir -p "$W/docker"; [ ! -d /home/runner/.docker/cli-plugins ] || cp -r /home/runner/.docker/cli-plugins "$W/docker/"
fail() { echo "::error::$*"; docker logs notenest 2>&1 | grep -v 'Setup code' | tail -20 || true; exit 1; }
block() { awk -v b="\`\`\`bash $1" '$0==b{on=1;next} /^```/{on=0} on' unraid/INSTALL.md > "$W/$1.sh"; [ -s "$W/$1.sh" ] || fail "no block $1"; (cd unraid && bash -eu -o pipefail "$W/$1.sh"); }
refuses() { local out; if out=$(block check 2>&1); then fail "the check should stop: $2"; fi; grep -q "STOP: .*$1" <<< "$out" || fail "expected '$1', got: $out"; echo "ok  the check stops: $2"; }

echo "--- the three files agree"
node - <<'JS'
const fs = require("fs"), { execFileSync } = require("child_process"), assert = require("assert");
const m = JSON.parse(fs.readFileSync("unraid/manifest.json", "utf8")), xml = fs.readFileSync("notenest-unraid.xml", "utf8");
const c = JSON.parse(execFileSync("docker", ["compose", "-f", "unraid/compose.yaml", "config", "--format", "json"], { encoding: "utf8" })), s = c.services.notenest;
const V = /^# NoteNest ([0-9.]+[0-9])\./.exec(fs.readFileSync("unraid/compose.yaml", "utf8"))[1];
assert.match(m.image, /^ghcr\.io\/zeecreations\/notenest@sha256:[0-9a-f]{64}$/); assert.equal(s.image, m.image); assert(xml.includes(`<Repository>${m.image}</Repository>`));
assert.deepEqual(s.ports.map((p) => [p.host_ip, +p.published, p.target]), m.ports.map((p) => [p.host_ip, p.published, p.target])); assert(xml.includes("-p 127.0.0.1:8787:8787") && !xml.includes('Type="Port"'));
assert.deepEqual(s.volumes.map((v) => v.source), [m.appdata, ...m.shares]); for (const d of [m.appdata, ...m.shares]) assert(xml.includes(`>${d}</Config>`));
assert.equal(s.container_name, m.container); assert.equal(s.restart, m.restart); assert.equal(+s.mem_limit, parseInt(m.limits.mem) * 2 ** 20);
assert(!s.privileged && !s.network_mode && !s.cap_add && s.read_only && s.cap_drop.includes("ALL")); fs.writeFileSync(process.env.STANDIN + "/version", V); console.log("ok ", V, m.image);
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
curl -fsS "$A/api/health" | grep -q "\"version\":\"$(cat "$STANDIN/version")\"" || fail "the files name another version than the image reports"
[ ! -e /mnt/cache/appdata/notenest/setup-token.txt ] || fail "the setup code file is still there"
api() { curl -fsS -b "$W/jar" -H "origin: $A" "$@"; }
printf '%s' '---
title: Sample
---
A sample note.' > /mnt/user/notes/Sample.md
node -e 'for (let i = 0; i < 5000; i++) require("fs").writeFileSync(`/mnt/user/notes/Old ${i}.md`, `Sample ${i}\n\n` + "Words to index. ".repeat(100))'; chown -R 99:100 /mnt/user/notes
has() { api "$A/api/titles?q=$1" | grep -q "\"title\":\"$2\""; }
both() { has Sample Sample && has Old%204999 'Old 4999'; }
for _ in $(seq 90); do both && break; sleep 1; done; both || fail "the notes did not all show up"
head -c 100000000 /dev/urandom > "$W/big.bin"; H=$(sha256sum "$W/big.bin" | cut -d' ' -f1)
api -X PUT -T "$W/big.bin" "$A/api/attachments/$H?ext=bin" > /dev/null; echo "ok  5,001 notes and a 100 MB file are in; the most memory used at once, file cache included: $(($(cat "/sys/fs/cgroup/system.slice/docker-$(docker inspect notenest --format '{{.Id}}').scope/memory.peak") >> 20)) of 512 MB; now $(docker stats --no-stream --format '{{.MemUsage}}' notenest)"
F=/mnt/cache/appdata/.stacks/notenest/compose.yaml; docker compose -f "$F" down -t 30 2> /dev/null; docker compose -f "$F" up -d --wait 2> /dev/null
both || fail "the notes or the sign-in are gone"
[ "$(api "$A/api/attachments/$H?ext=bin" | sha256sum | cut -d' ' -f1)" = "$H" ] || fail "the file changed"; echo "ok  the sign-in, the notes and the file are still there with a new container"
IP=$(hostname -I | cut -d' ' -f1); ! curl -sS --max-time 5 -H 'x-forwarded-proto: https' "http://$IP:8787/api/health" 2> /dev/null || fail "reachable at $IP"; echo "ok  nothing answers at the machine's network address"
[ "$(docker inspect notenest --format '{{.State.OOMKilled}} {{.RestartCount}}')" = "false 0" ] || fail "it ran out of memory or restarted"

echo "--- the same data with the manifest's settings, as the Unraid Ops Broker lays it out"
docker compose -f "$F" down -t 30 2> /dev/null
mapfile -t R < <(node -e 'const m = JSON.parse(require("fs").readFileSync("unraid/manifest.json")); console.log(["--name", m.container, "--memory", m.limits.mem, ...m.ports.flatMap((p) => ["-p", `${p.host_ip}:${p.published}:${p.target}`]), "-v", `${m.appdata}:/config`, "-v", `${m.shares[0]}:/data`, ...Object.entries(m.env).flatMap(([k, v]) => ["-e", `${k}=${v}`]), m.image].join("\n"))')
healthy() { for _ in $(seq 60); do [ "$(docker inspect notenest --format '{{.State.Health.Status}}')" = healthy ] && return; sleep 1; done; fail "the manifest's container is not healthy"; }
docker run -d "${R[@]}" > /dev/null; healthy; both || fail "the manifest's container does not have the notes"
[ "$(docker inspect notenest --format '{{.State.OOMKilled}}')" = false ] || fail "out of memory"; docker stop -t 30 notenest > /dev/null; docker logs notenest | grep -q "Closed cleanly" || fail "it did not close cleanly"; docker rm -v notenest > /dev/null
mkdir -p "$W/empty/config" "$W/empty/notes"; docker run -d "${R[@]//\/mnt\/cache\/appdata\/notenest:/$W/empty/config:}" > /dev/null 2>&1 || fail "it did not start with a folder made by root"; healthy; docker rm -fv notenest > /dev/null
echo "ok  the manifest's settings work, with existing data and with a new folder made by root"
docker compose -f "$F" up -d --wait 2> /dev/null

echo "--- undo"
block undo; [ -s /mnt/user/notes/Sample.md ] || fail "undo touched the notes"
[ -n "$(find /mnt/cache/appdata/.removed -name state.db)" ] || fail "undo lost the databases"; ! tailscale serve status | grep -q 8443 || fail "the address is still there"
rm -r /mnt/user/notes; block check; echo "ok  the server is as it was, and the notes and databases were kept"
