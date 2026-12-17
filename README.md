# Installation

```bash
curl -fsSL greyxp1.github.io/nixconf/i | bash
```
To restore deferred secrets after your first sign-in, run `sudo restore-secrets`, paste your age key, and reboot once.

# T3 Code

On each host using T3 Connect, run `t3 connect link`, then `systemctl --user restart t3code`.

# Notes

Syncthing keeps `~/Sync/Notes` in sync on every host and `/storage/emulated/0/Documents/Notes` on the phone.

A reinstalled host restores its Syncthing identity from `secrets` and syncs again by itself. For a new host:

1. Read its ID from a peer's pending devices or with `syncthing device-id --home ~/.config/syncthing`, and set it in `devices` in `modules/core/syncthing.nix`.
2. Store its identity with `EDITOR=- nix-secrets --flake .#<host> edit syncthing/<host>/cert < ~/.config/syncthing/cert.pem`, and the same for `key`.
3. Rebuild every host.
4. On the phone, accept each host Syncthing-Fork offers. For a new phone, also accept the `notes` folder at `/storage/emulated/0/Documents/Notes` and open that folder as an Obsidian vault.
