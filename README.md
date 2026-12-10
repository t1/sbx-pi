# sbx-pi

Runs the [pi coding agent](https://github.com/badlogic/pi-mono) inside a
[Docker Sandbox](https://docs.docker.com/ai/sandboxes/) (`sbx`), so pi works
on your project files without touching the host directly.

## Layout

- `spec.yaml` — the sandbox kit (schemaVersion 2, `kind: sandbox`). It declares
  the base image, the `pi` entrypoint, allowed network hosts, and install steps.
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
