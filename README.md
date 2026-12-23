<img src="icon.png" width="96" alt="">

# NoteNest

Your markdown notes, in plain files, on your own server and computers. Downloads are on the [releases page](https://github.com/ZeeCreations/NoteNest-Releases/releases/latest).

- **Windows:** `NoteNest-<version>-win-x64.exe`. Windows may warn because the installer is not signed by Microsoft: choose More info, then Run anyway.
- **Mac (Apple silicon):** `NoteNest-<version>-mac-arm64.dmg`. Drag NoteNest to Applications. The first time, open System Settings, Privacy & Security, and choose Open Anyway.
- **Server (Docker, Unraid):** image `ghcr.io/zeecreations/notenest`, template [notenest-unraid.xml](notenest-unraid.xml).

## Server

1. In Unraid, save the template to `/boot/config/plugins/dockerMan/templates-user/`, then Docker, Add Container, NoteNest. Keep Data on the cache pool (`/mnt/cache/appdata/notenest`).
2. On the server, run `tailscale serve --bg 8787`. Signing in only works over the https address this gives you.
3. Open that address and type the setup code from the container's log.
4. Add each computer or phone in Settings, Devices and access.

Files named `f-…` are the pieces that updates fetch.
