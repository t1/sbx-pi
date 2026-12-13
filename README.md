# sbx-pi

Runs the [pi coding agent](https://github.com/badlogic/pi-mono) inside a
[Docker Sandbox](https://docs.docker.com/ai/sandboxes/) (`sbx`) — preconfigured
with the [tdder](https://github.com/t1/tdder) skill set and your
[Requesty](https://requesty.ai) provider (via the bind-mounted host
`models.json`). Everything — Node, pi, JDK, Maven, jbang, Docker CLI, pi
packages — is baked into a custom image, so sandbox creation installs nothing
and pi starts fast with zero startup network chatter.

## Quick start

Prerequisites: `sbx` CLI, Docker Desktop (running), and a valid host pi
config at `~/.pi/agent/models.json` (at least one provider — it's bind-mounted
into every sandbox, so a missing or broken file fails the run).

Assuming you're in the repo directory (the alias below bakes in `$PWD` at
definition time):

```sh
# 1. Build the image and load it into the sbx VM image store (once, and
#    again after changing the Dockerfile)
./scripts/build.sh

# 2. Short alias (bind-mounts your host pi models config read-only, passes
#    the API key from your shell env)
alias sbx-pi="sbx run $PWD . ~/.pi/agent/models.json:/home/agent/.pi/agent/models.json:ro -e REQUESTY_API_KEY"

# 3. Run it
sbx-pi

# advanced: pass args to sbx, e.g. to name the sandbox (default derives from the current dir)
sbx-pi --name myproj

# advanced: pass args through to pi, e.g. help
sbx-pi -- --help

# advanced: non-interactive: create detached, then exec commands inside
sbx-pi -d --name myproj .
sbx exec -e REQUESTY_API_KEY myproj pi --list-models
```

## Configuration

- **`models.json`** — your host pi config is bind-mounted read-only into every sandbox, so providers and API keys stay
  on the host; host edits apply on the next sandbox start. Pass the key per run: `-e REQUESTY_API_KEY`. Verify inside a
  sandbox: `sbx exec -e REQUESTY_API_KEY <sandbox> pi --list-models`
- **`settings.json`** — baked into sandboxes via `files/`, with the same packages as the host pi minus nono-specific
  ones (`git:github.com/t1/tdder`, `npm:pi-requesty-discover`, builtins `mcp`, `tool-search`). After editing it,
  recreate the sandbox (`sbx rm --force <name>`) to pick up changes.
- **Network** — if your pi config uses a different provider, add its hostname to `permissions.network.allow` in
  `spec.yaml`.

## Why it's built this way

- **No package installs at sandbox creation** — the Fedora-based image (`Dockerfile`) has everything preinstalled, so
  creating a sandbox is fast and generates no OS package-mirror traffic.
- **Local-only image flow** — `scripts/build.sh` loads the image straight into the sbx VM image store via the sandboxd
  socket; nothing is pushed to any registry (`spec.yaml` references `127.0.0.1:5411/sbx-pi:local`).
- **Nothing pinned** — the build floats (`fedora:latest`, latest official Node tarball, latest jbang, unpinned pi
  packages) and sandboxes run pi with `PI_OFFLINE=1`, using exactly the baked packages. Freshness comes from rebuilding;
  only CI action pins and `NODE_VERSION` are versioned (Renovate).
- **CI as the safety gate** — `.github/workflows/image.yml` builds the image on every relevant push and weekly,
  generates an SBOM, scans with Trivy (fails on CRITICAL; HIGH findings are uploaded as an artifact), and smoke-tests pi
  against a stub LLM — so a breaking upstream release is caught there before you rebuild locally. Running sandboxes are
  never affected; only newly created ones use a new image.

## Hacking on the kit

- `spec.yaml` — the sandbox kit (schemaVersion 2): image, `pi` entrypoint, network allow list, env (`PI_OFFLINE=1`, …),
  no install steps.
- `Dockerfile` — the prebaked image.
- `scripts/build.sh` — `docker build` + load into the VM image store.
- `.github/workflows/image.yml` — CI (see above).
- `renovate.json` — bumps the GitHub Action pins and `NODE_VERSION` weekly.
- `files/` — pi `settings.json` seeded into sandboxes at creation.
- Validate the kit after changing it: `sbx kit validate . --offline` (from the repo directory)
