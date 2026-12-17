# Sandbox execution rules (Linux aarch64)

- You run inside a Linux (aarch64) sandbox. The bind-mounted workspace's
  `node_modules` may have been installed on macOS: its native binaries
  (esbuild, rollup, oxc/tsgo, sharp, …) are then darwin-only Mach-O files and
  cannot load here. vitest/tsc then fail with native-binding or
  "unsupported platform" errors — that is an environment problem, not a code
  problem. Never report it as a bug in the project.
- When that happens, fix the environment: run `npm install` (or `npm rebuild`)
  inside the sandbox so npm fetches the linux-arm64 optional dependencies from
  registry.npmjs.org (allowed by the sandbox proxy; GitHub release assets are
  blocked). Then rerun the tests.
- Tests must run in the sandbox — do not suggest running them on the host.
- `tsc` is pure JS and platform-independent: typechecking works regardless of
  native bindings. Use the sandbox's `tsc`/`npx tsc` for typechecks.
