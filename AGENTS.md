# AGENTS.md — sbx-pi

Rules for agents working in this repo or inside an sbx-pi sandbox:

- **Model references are `provider/model`** (slash, not colon) — e.g. `--model fake/ho-bot`.
- **`models.json` is a read-only bind mount** from the host (`~/.pi/agent/models.json` → `/home/agent/.pi/agent/models.json`). Never edit it in-sandbox; edit the host file, it applies on next sandbox start.
- **`settings.json` is baked into the image at sandbox creation** via `files/` — edit `files/home/.pi/agent/settings.json` in the repo and recreate the sandbox (`sbx rm --force <name>`); in-sandbox edits are lost and pi also writes to it at runtime.
- **`PI_OFFLINE=1`** is set in sandboxes: pi uses exactly the baked packages, no startup update checks. To change packages, edit `files/.../settings.json` and rebuild the image (`./scripts/build.sh`).
- **`sbx run` without `--name`** derives a default sandbox name from the kit/dir; reusing it with a different workspace fails — pass `--name` or `sbx rm --force` first.
- **Sessions persist per sandbox on the host**: `scripts/sbx-pi` bind-mounts `~/.pi/sbx-pi/sessions/<workspace>` rw at `/home/agent/.pi/agent/sessions`, so a sandbox's own sessions survive `sbx rm --force <name>`. Never mount another sandbox's session dir (or a shared host sessions dir) — a sandbox must only ever see its own sessions.
