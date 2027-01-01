# NoteNest on Unraid: install sheet

For a program or a person. Run the blocks in order, as root on the Unraid server. Each block prints `ok` lines and ends with success, or prints `STOP` and ends with an error. After a `STOP`, do nothing further: nothing in the next block has happened yet.

The owner approves the install before step 2. Step 1 changes nothing.

| What | Setting |
| --- | --- |
| Program | One container, `notenest`, from the exact image in [manifest.json](manifest.json) |
| Can write to | `/mnt/cache/appdata/notenest` (databases) and `/mnt/user/notes` (the notes). Nothing else |
| Reachable from | Your Tailscale devices, at `https://<server name>:8443`. Not from the home network or the internet |
| Runs as | `nobody:users` (99:100), no extra rights, read-only program files, at most 512 MB of memory and 2 processor cores |
| Goes out to | Nothing, until Notion is connected in Settings. Then `api.notion.com` only, or your own Web AI Hub if you use that |

## Needs the owner

1. Approve the install.
2. If step 1 says so: sign the server in to Tailscale, or turn on MagicDNS and HTTPS Certificates on [Tailscale's DNS page](https://login.tailscale.com/admin/dns).
3. After step 4: open the address and type the setup code.

## 1. Check, changing nothing

```bash check
stop() { echo "STOP: $*"; exit 1; }
[ "$(uname -m)" = x86_64 ] || stop "this image is for Intel and AMD processors only"
# Without a pool named cache, /mnt/cache is memory, and everything in it is lost at the next restart.
mountpoint -q /mnt/cache || stop "there is no pool named cache. Change /mnt/cache to a real pool in compose.yaml, manifest.json and this sheet"
mountpoint -q /mnt/user || stop "the array is not started"
[ "$(df -Pm /mnt/cache | awk 'NR==2{print $4}')" -ge 2048 ] || stop "less than 2 GB free on the cache pool"
docker info > /dev/null 2>&1 || stop "Docker is off. Turn it on in Settings, Docker"
docker compose version > /dev/null 2>&1 || stop "Docker Compose is missing. Install the Compose Manager Plus plugin"
[ -z "$(docker ps -aq --filter 'name=^/?[Nn]ote[Nn]est$')" ] || stop "a NoteNest container is already there"
[ ! -e /mnt/cache/appdata/notenest ] || stop "/mnt/cache/appdata/notenest is already there, so this is not a first install"
[ -z "$(ls -A /mnt/user/notes 2> /dev/null)" ] || stop "/mnt/user/notes already holds files. Ask the owner before NoteNest uses it"
[ -z "$(ss -Hltn 'sport = :8787')" ] || stop "port 8787 is in use"
[ -z "$(ss -Hltn 'sport = :8443')" ] || stop "port 8443 is in use"
command -v tailscale > /dev/null || stop "the Tailscale plugin is not installed"
S=$(tailscale status --json) || stop "Tailscale is not running"
grep -q '"BackendState": *"Running"' <<< "$S" || stop "Tailscale is not signed in"
grep -qE '"CertDomains": *\[' <<< "$S" || stop "HTTPS Certificates are off in Tailscale"
! tailscale serve status 2> /dev/null | grep -q ':8443' || stop "Tailscale already uses port 8443 for something else"
echo "ok  ready to install"
```

## 2. Install

Put [compose.yaml](compose.yaml) beside this sheet and run the block from that folder.

```bash install
[ -f compose.yaml ] || { echo "STOP: compose.yaml is not in this folder"; exit 1; }
# The Compose file stays outside the folder NoteNest can write to.
mkdir -p /mnt/cache/appdata/notenest /mnt/user/notes /mnt/cache/appdata/.stacks/notenest
cp compose.yaml /mnt/cache/appdata/.stacks/notenest/compose.yaml
chown 99:100 /mnt/cache/appdata/notenest /mnt/user/notes
chmod 700 /mnt/cache/appdata/notenest; chmod 775 /mnt/user/notes
docker compose -f /mnt/cache/appdata/.stacks/notenest/compose.yaml up -d --wait --wait-timeout 90 || { echo "STOP: NoteNest did not start. Run Undo"; exit 1; }
tailscale serve --bg --https=8443 http://127.0.0.1:8787 > /dev/null || { echo "STOP: Tailscale did not accept the address. Run Undo"; exit 1; }
echo "ok  installed"
```

### Only with Web AI Hub

From NoteNest 0.1.3, the copy of your notes in Notion can go through your own Web AI Hub (1.10.0 or newer), which holds the Notion key. Before step 2, make the folder `/mnt/cache/appdata/.stacks/notenest` and put the hub's address in a file named `.env` there. Several addresses go with commas; the first that answers is used. The address must work from inside a container, so not `localhost`.

```
NOTENEST_HUB=http://<hub address>:47920
```

Then the owner opens Settings, Notion mirror in NoteNest, chooses "Use the hub" and approves NoteNest in the hub. Without this file, the Notion copy works with the owner's own integration token.

## 3. Check that it works and keeps its data

This block restarts NoteNest once, by removing the container and making it again.

```bash verify
stop() { echo "STOP: $*. Run Undo"; exit 1; }
F=/mnt/cache/appdata/.stacks/notenest/compose.yaml; T=/mnt/cache/appdata/notenest/setup-token.txt
WANT=$(grep -o 'sha256:[0-9a-f]\{64\}' "$F"); NAME=$(tailscale status --json | sed -n '/"Self"/,/^  }/s/.*"DNSName": *"\([^"]*\)\.".*/\1/p' | head -1)
[ -n "$NAME" ] || stop "Tailscale gave no name for this server"
docker inspect notenest --format '{{.Config.Image}}' | grep -q "@$WANT$" || stop "it is not the approved image"
[ "$(ss -Hltn 'sport = :8787' | awk '{print $4}')" = 127.0.0.1:8787 ] || stop "port 8787 is open to more than this server"
echo "ok  the approved image, closed to the home network"
curl -fsS --retry 5 --retry-all-errors --max-time 60 "https://$NAME:8443/api/health" | grep -q '"app":"NoteNest"' || stop "https://$NAME:8443 does not answer"
echo "ok  answers at its Tailscale address"
[ -s "$T" ] && BEFORE=$(sha256sum < "$T") || stop "there is no setup code"
docker compose -f "$F" down -t 30 2> /dev/null; docker compose -f "$F" up -d --wait --wait-timeout 90 2> /dev/null || stop "it did not start again"
[ "$(sha256sum < "$T")" = "$BEFORE" ] || stop "it lost its data in the restart"
curl -fsS --retry 5 --retry-all-errors --max-time 60 "https://$NAME:8443/api/health" > /dev/null || stop "it does not answer after the restart"
echo "ok  kept its data through a restart"
echo "ok  open https://$NAME:8443"
```

## 4. Hand over

Give the owner the address from step 3 and the setup code from `/mnt/cache/appdata/notenest/setup-token.txt`. The code gives full access to the notes, so show it on the owner's own screen only. Never put it in a log, a chat, a ticket or an AI's answer. NoteNest deletes the file when the code is used.

The owner types the code once, then adds other devices in Settings, Devices and access.

## Undo

Removes the container and its address. It deletes no data: the notes stay in `/mnt/user/notes`, and the databases move to a dated folder.

```bash undo
F=/mnt/cache/appdata/.stacks/notenest/compose.yaml
[ ! -f "$F" ] || docker compose -f "$F" down -t 30
! tailscale serve status 2> /dev/null | grep -q ':8443' || tailscale serve --https=8443 off
if [ -d /mnt/cache/appdata/notenest ]; then TO=/mnt/cache/appdata/.removed/notenest-$(date +%Y%m%d-%H%M%S); mkdir -p "${TO%/*}"; mv /mnt/cache/appdata/notenest "$TO"; [ ! -f "$F" ] || mv "$F" "$TO/"; echo "ok  databases kept in $TO"; fi
[ -z "$(docker ps -aq --filter 'name=^/?[Nn]ote[Nn]est$')" ] || { echo "STOP: the container is still there"; exit 1; }
echo "ok  NoteNest is removed. The notes are still in /mnt/user/notes"
```

Undo follows only an install made with this sheet: step 1 refuses to continue if port 8443 or the folders already belong to something else.

## Updates

The server on Unraid never updates itself. A new version is a new image in `manifest.json` and `compose.yaml`, approved as its own job. Stop the container and copy `/mnt/cache/appdata/notenest` first, so the old version can come back with its own data.

## Through the Unraid Ops Broker

[manifest.json](manifest.json) is the same install in the broker's own format (`zee-stack/1`). It uses the same image, port and two folders, so either way finds the same data. The broker writes its own Compose file; don't use both at once. For Web AI Hub, add `NOTENEST_HUB` to `env`. The format cannot express four things, which the installer or its owner must arrange:

1. The Tailscale address: `tailscale serve --bg --https=8443 http://127.0.0.1:8787`. Without it nobody can sign in.
2. The setup code, shown to the owner only, as in step 4.
3. Up to 30 seconds to stop, so the databases close cleanly.
4. `/mnt/user/notes` as an allowed share: the broker's `onboardShareRoots` has to cover it. The notes also need a backup of their own, because the manifest backs up the databases only.

## Tested, and not

[tests/unraid.sh](../tests/unraid.sh) runs these exact blocks on a GitHub test machine, with a stand-in for Tailscale. It also signs in, adds 5,000 sample notes, uploads a 100 MB file, recreates the container and reads them back. Then it starts the same data with the manifest's settings. The sheet has not run on a real Unraid server or with real Tailscale yet.
