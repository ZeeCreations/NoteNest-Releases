<img src="icon.png" width="96" alt="">

# NoteNest

Your markdown notes, in plain files, on your own server and computers. Downloads are on the [releases page](https://github.com/ZeeCreations/NoteNest-Releases/releases/latest).

- **Windows:** `NoteNest-<version>-win-x64.exe`. Windows may warn because the installer is not signed by Microsoft: choose More info, then Run anyway.
- **Mac (Apple silicon):** `NoteNest-<version>-mac-arm64.dmg`. Drag NoteNest to Applications. The first time, open System Settings, Privacy & Security, and choose Open Anyway.
- **Server (Unraid):** see below. The image is public, so nobody needs to sign in to download it.

## Server

NoteNest's server is one container. It is reachable only from your own Tailscale devices, over https, and not from the home network or the internet.

- [unraid/INSTALL.md](unraid/INSTALL.md) is the whole install: checks first, the exact settings, checks afterwards, and how to undo it. A program or a person can run it.
- [unraid/manifest.json](unraid/manifest.json) holds the same settings for an installer.
- [notenest-unraid.xml](notenest-unraid.xml) is a template for Unraid's own Docker page. It installs the container only; the sheet's Tailscale address is still needed.

All three name one exact image, never "latest".

Files named `f-…` are the pieces that updates fetch.
