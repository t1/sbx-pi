# sbx-pi

Runs the [pi coding agent](https://github.com/badlogic/pi-mono) inside a
[Docker Sandbox](https://docs.docker.com/ai/sandboxes/) (`sbx`), so pi works
on your project files without touching the host directly.

## Layout

- `spec.yaml` — the sandbox kit (schemaVersion 2, `kind: sandbox`). It declares
  the prebuilt image, the `pi` entrypoint, and allowed network hosts. No install
  steps: the image is prebaked.
- `Dockerfile` — builds the sandbox image (Fedora base; node/pi, JDK 25, Maven,
  fd, jbang, Docker CLI, gh all preinstalled, unpinned).
- `.github/workflows/image.yml` — CI: builds the image, generates an SBOM (syft),
  scans it (Trivy, fails on CRITICAL/HIGH), and smoke-tests pi against a stub
  model that answers "ho". Nothing is pushed; images are built and loaded
  locally (see below).
- `scripts/build.sh` — builds the image and loads it into the sbx VM store.
- `renovate.json` — Renovate for CI hygiene only: bumps the GitHub Action pins
  in `.github/workflows/image.yml` (Trivy stays on `:latest` — its CVE DB is
  downloaded fresh at every scan anyway, and the image's own contents float
  via the weekly CI rebuild.)
- `files/` — pi config seeded into sandboxes at creation.
- This README.

## Setup

Validate the kit any time:

```sh
sbx kit validate /Users/rdohna/workspace/tools/sbx-pi --offline
```

`pi` is not a built-in sbx agent, so there is no `kit.shortcuts.pi` setting —
reference the kit by its absolute path (local kits are allowed by default via
`kit.allowLocalKits`). A shell alias keeps it short:

```sh
alias sbx-pi='sbx run /Users/rdohna/workspace/tools/sbx-pi'
```

## Usage

```sh
# interactive session, current directory mounted as the workspace
sbx run /Users/rdohna/workspace/tools/sbx-pi . -e REQUESTY_API_KEY

# named sandbox on a specific project
sbx run --name myproj /Users/rdohna/workspace/tools/sbx-pi /path/to/project -e REQUESTY_API_KEY

# pass args through to pi
sbx run /Users/rdohna/workspace/tools/sbx-pi -- --help

# non-interactive: create detached, then exec commands inside
sbx run -d --name myproj /Users/rdohna/workspace/tools/sbx-pi /path/to/project
sbx exec -e REQUESTY_API_KEY myproj pi --list-models
```

Or alias it (run from any project directory):

```sh
alias sbx-pi='sbx run /Users/rdohna/workspace/tools/sbx-pi . -e REQUESTY_API_KEY'
```

The host workspace is mounted at the same absolute path inside the sandbox.

## Extensions & packages

`files/home/.pi/agent/settings.json` loads the same packages as the host pi,
minus the nono-specific ones:

- `git:github.com/t1/tdder` — installed on first start (needs `github.com` egress)
- `npm:pi-requesty-discover`
- builtin extensions: `mcp`, `tool-search`

## Credentials / model provider

pi's config is seeded into the sandbox via `files/home/.pi/agent/`:

- `models.json` — a `requesty-export` provider pointing at
  `https://router.eu.requesty.ai/v1` with `apiKey: "${REQUESTY_API_KEY}"`,
  pre-seeded with the `mistral/mistral-large-4` and `tensorx/glm-5.3` models
- `settings.json` — default provider/model plus the `npm:pi-requesty-discover`
  package, so the full catalog can be refreshed in-session with the
  `/requesty-discover` slash command

Pass the key per run from your shell env (never bake it into the kit or image):

```sh
sbx run /Users/rdohna/workspace/tools/sbx-pi -e REQUESTY_API_KEY
```

`-e KEY` (bare) takes the value from your current environment. Verify inside a
sandbox with:

```sh
sbx exec -e REQUESTY_API_KEY <sandbox> pi --list-models
```

If your pi config uses a different provider, add its hostname to
`permissions.network.allow` in `spec.yaml`.

Note: config files are baked in at sandbox creation — after editing `files/`,
recreate the sandbox (`sbx rm --force <name>`) to pick up the changes.

## Image & updates (local-only, no registry push)

`spec.yaml` references `127.0.0.1:5411/sbx-pi:local`. After changing the
`Dockerfile` or `files/`, build and load in one step — no push anywhere:

```sh
./scripts/build.sh   # docker build + load into the sbx VM image store
```

Nothing is pinned anywhere in the repo: the image build bakes whatever is
latest (floating `fedora:latest`, official Node tarball, JDK 25, jbang,
unpinned pi packages), and sandboxes run pi with `PI_OFFLINE=1`, so they use
exactly the baked packages with zero startup update checks. Freshness comes
from rebuilding: CI builds + scans (Trivy) + smoke-tests on every push and on
a weekly schedule, so a breaking upstream release is caught there before you
rebuild locally. Running sandboxes are never affected — only newly created
ones use the new image.
