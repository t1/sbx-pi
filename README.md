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

Run from the workspace directory you want the sandbox to open (the kit itself
is resolved relative to the script, so you can invoke it from anywhere):

```sh
# 1. (Optional) Build the image and load it into the sbx VM image store —
#    `scripts/sbx-pi` does this automatically on first run if the base image
#    is missing; run it manually only after changing the Dockerfile:
#    ./scripts/build.sh

# 2. Short alias (optional) — the script bind-mounts your host pi models
#    config read-only, persists this workspace's pi sessions in its own
#    per-project host dir, shares your host tool caches (~/.m2, ~/.gradle,
#    ~/.npm, ~/.jbang, ~/.cache) rw, and passes the API key from your shell env.
#    Sessions live on the host in ~/.pi/agent/sessions/--<workspace>--/
#    (the same dir pi uses for that working directory) and are mounted rw
#    at the same path in the sandbox — each workspace gets its own dir,
#    so sandboxes never see other workspaces' sessions.
alias sbx-pi="$PWD/scripts/sbx-pi"

# 3. Run it
sbx-pi

# advanced: pass args to sbx, e.g. to name the sandbox (default derives from the current dir)
sbx-pi --name myproj

# advanced: pass args through to pi, e.g. help
sbx-pi -- --help

# advanced: non-interactive: create detached, then exec commands inside
sbx-pi --detach --name myproj .
sbx exec -e REQUESTY_API_KEY myproj pi --list-models
```

## Configuration

- **`models.json`** — your host pi config is bind-mounted read-only into every sandbox, so providers and API keys stay
  on the host; host edits apply on the next sandbox start. Pass the key per run: `-e REQUESTY_API_KEY`. Verify inside a
  sandbox: `sbx exec -e REQUESTY_API_KEY <sandbox> pi --list-models`
- **Sessions** — pi sessions persist on the host in `~/.pi/agent/sessions/--<workspace>--/`, the exact per-project dir pi itself uses
  for that working directory, bind-mounted rw at the same path inside the sandbox — so they survive `sbx rm --force <name>` and show up
  where host-run pi expects them. Each sandbox mounts only its own workspace's dir: sessions are never shared with or visible to
  sandboxes of other workspaces, and the shared base is never mounted directly.
- **Host tool caches** — `~/.m2/repository`, `~/.gradle`, `~/.npm/_cacache`, `~/.jbang`, and `~/.cache` are bind-mounted rw
  at the same paths inside the sandbox, so Maven/Gradle/npm/jbang builds share the host's caches: no re-downloading per
  sandbox, and artifacts fetched inside a sandbox land on the host. Only the cache dirs are mounted — not `~/.m2/settings.xml`
  or `~/.npmrc`, which may hold credentials. These caches are not transactional — don't run host and sandbox builds
  concurrently on the same artifacts.
- **`settings.json`** — baked into the image (`docker-settings.json`), not via kit `files/`, so variant images can extend its `packages` list. Contains the same packages as the host pi minus nono-specific ones (builtins `mcp`, `tool-search` stay enabled).
- **Packages per workspace (`apm.toml`)** — see "Workspace packages" below.
- **Network** — if your pi config uses a different provider, add its hostname to `permissions.network.allow` in
  `spec.yaml`.

### Workspace packages (`apm.toml`)

Drop an [`apm.toml`](https://microsoft.github.io/apm/) in the workspace root to bake extra pi packages into that
project's sandbox image:

```toml
[dependencies]
"apm:github.com/myorg/my-skills" = "1.0.0"
"npm:some-pi-package" = "^2.0.0"
```

On the next `sbx-pi` start, `scripts/sbx-pi` hashes the manifest (plus `apm.toml.lock` if present) and builds a
variant image `127.0.0.1:5411/sbx-pi:local-<hash12>` on top of the base image with those refs `pi install`ed
(`apm:github.com/x/y` is normalized to pi's `git:github.com/x/y`). The sandbox then runs that variant via a
temporary copy of the kit. Consequences:

- Change the manifest → new hash → automatic rebuild on next start; unchanged manifest → image reused, no rebuild.
- No `apm.toml` → the default refs (`git:github.com/t1/tdder`, `npm:pi-requesty-discover`) are used, so the base
  image alone is no longer sufficient — every workspace gets a variant.
- Variant images unused for 30 days are pruned (last-used tracked via mtime in `~/.config/sbx-pi/last-used/`; the base
  image is never pruned). Tune with `SBX_PI_PRUNE_AFTER_DAYS`; state dir override: `SBX_PI_STATE_DIR`.
- Like the base image, variant tags can be `docker push`ed when publishing images.
- Trust note: the manifest is repo-controlled, so cloning a project and running `sbx-pi` executes `pi install` of
  whatever it lists (same trust level as the base image build). Review third-party `apm.toml` before running.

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
- `scripts/sbx-pi` — the `sbx-pi` runner: bind-mounts `models.json` (ro), the per-workspace sessions dir (rw) and the
  host tool caches (rw), resolves/builds the workspace's variant image (see above), then `sbx run`.
- `scripts/lib.sh` — the variant-image logic (manifest hashing, apm.toml parsing, build/load/prune), sourced by
  `scripts/sbx-pi` and the tests.
- `.github/workflows/image.yml` — CI (see above).
- `renovate.json` — bumps the GitHub Action pins and `NODE_VERSION` weekly.
- `files/` — pi `APPEND_SYSTEM.md` seeded into sandboxes at creation (`settings.json` moved to `docker-settings.json`, baked into the image).
- Validate the kit after changing it: `sbx kit validate . --offline` (from the repo directory)
- `tests/test-lib.sh` / `tests/test-image.sh` — unit tests with stubbed sbx/docker/curl (run anywhere); `tests/e2e.sh` —
  end-to-end on the host against the real sbx VM (`sh tests/e2e.sh`, `SKIP_BUILD=1` to skip the base image build).

Maintainer gotchas (mostly CI/Docker):

- nodejs.org names x86_64 `x64`, Docker's `TARGETARCH` is `amd64` — map with
  `sed 's/^amd64$/x64/'` (`${var/…/…}` is not dash-safe). Fedora's base image
  has no `xz`: use the node `.tar.gz` + `tar -xzf`.
- Trivy moved to GHCR: `ghcr.io/aquasecurity/trivy:latest` (Docker Hub repo is
  gone). `--ignorefile .trivyignore` needs the repo mounted into the scanner
  container (`-v "$PWD:/work" -w /work`).
- Do NOT set `ENTRYPOINT ["pi"]` on the image: the kit's `spec.yaml` entrypoint
  must run as PID 1 directly — with an image entrypoint, sbx's tty proxy
  SIGKILLs the agent (exit 137) on a bare-Ctrl (NUL) keypress. CI invokes pi
  explicitly (`docker run <image> pi …`). Smoke-test HOME must be
  world-writable (`chmod -R a+rwX`) because the image runs as non-root `agent`.
- pi smoke-test contract: model ref `provider/model`, and the stub LLM must
  answer SSE (`text/event-stream` chunks + `[DONE]`), plain JSON fails with
  "Stream ended without finish_reason".
- Renovate: `regex` is not a valid `matchManagers` value — scope regex rules
  with `matchFileNames`. `paths`/`paths-ignore` are mutually exclusive, and
  `schedule`/`workflow_dispatch` ignore path filters.
