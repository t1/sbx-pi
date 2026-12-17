# AGENTS.md — sbx-pi

Rules for agents working in this repo or inside an sbx-pi sandbox:

- **Model references are `provider/model`** (slash, not colon) — e.g. `--model fake/ho-bot`.
- **`models.json` is a read-only bind mount** from the host (`~/.pi/agent/models.json` → `/home/agent/.pi/agent/models.json`). Never edit it in-sandbox; edit the host file, it applies on next sandbox start.
- **`settings.json` is baked into the image at sandbox creation** via `files/` — edit `files/home/.pi/agent/settings.json` in the repo and recreate the sandbox (`sbx rm --force <name>`); in-sandbox edits are lost and pi also writes to it at runtime.
- **`PI_OFFLINE=1`** is set in sandboxes: pi uses exactly the baked packages, no startup update checks. To change packages, edit `files/.../settings.json` and rebuild the image (`./scripts/build.sh`).
- **`sbx run` without `--name`** derives a default sandbox name from the kit/dir; reusing it with a different workspace fails — pass `--name` or `sbx rm --force` first.
- **Host tool caches are bind-mounted rw** into every sandbox at the same paths (`scripts/sbx-pi`): `~/.m2/repository`, `~/.gradle`, `~/.npm/_cacache`, `~/.jbang`, `~/.cache` — so sandbox builds share the host caches instead of re-downloading per sandbox. Only cache dirs are mounted, never `~/.m2/settings.xml` or `~/.npmrc`. These caches are not transactional: don't run host and sandbox builds concurrently on the same artifacts.
- **Sessions persist per sandbox on the host**: `scripts/sbx-pi` bind-mounts `~/.pi/agent/sessions/--<workspace>--` rw at the same path inside the sandbox (`/home/agent/.pi/agent/sessions/--<workspace>--`) — exactly the per-project session dir pi itself uses for that working directory, so a sandbox's sessions survive `sbx rm --force <name>` and appear where host-run pi expects them. Never mount another workspace's session dir, or the shared `~/.pi/agent/sessions` base itself — a sandbox must only ever see its own workspace's sessions.
