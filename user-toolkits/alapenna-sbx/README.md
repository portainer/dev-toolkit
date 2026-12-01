# alapenna-sbx

A personal toolkit for running coding agents in [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/)
(`sbx`) microVMs, replacing the Apple-container devbox (`../alapenna-container`). The Mac keeps
`sbx`, Xcode and the SSH agents; the agents and toolchains run in the VM.

- `bin/sbox`: launcher that gives each sandbox its SSH profile's agent, and passes the env files
  and kits to `sbx env`.
- `sbxenv.personal.yaml`: personal base env file, passed before each project's `sbxenv.yaml`.
- `kits/`: kits layered on the `opencode` workload, built locally by sbx (see
  [`kits/README.md`](kits/README.md)).
- `bin/sbx-mcp-tools`: lists the tools a sandbox's MCP gateway exposes.

Host setup and daily use: to be written.

## Design decisions

- **Agent**: OpenCode on Docker's `opencode` workload, using Claude Code through `/connect`. This
  toolkit's pieces are mixins on that workload.
- **Kits are built locally** by sbx from their source directories, in sbx's managed builder
  sandbox (`SBX_KIT_BUILDER=sandbox`), so the Mac needs no Docker CLI, buildx or engine. Nothing
  is published.
- **One small mixin per toolchain** (`python`, `bun`, `go`, `rust`, `swift`, …), no shared
  "devtools" kit. Each project picks the kits it needs and pins versions through kit args, which
  keeps registries out of sandboxes that don't use them.
- **No interactive shell layer** in the VM (zsh, prompt, TUIs): the agent works there, not a
  person.
- **Each project carries its own `sbxenv.yaml`** at its root. It names the shared kits as
  `${{ env.args.kits }}/<kit>`, so no file holds a local path; `sbox` passes the personal base,
  then the project file, with `--env-arg kits=<this toolkit>/kits`. No `~/.sbxenv.yaml`. sbx takes
  the project directory from the first file, so project files resolve paths from themselves
  (`workspace: .`, `${{ env.fileDir }}`), never `env.projectDir`.
- **Mountless by default; a host mount only where host tooling must operate on the files**
  (Xcode projects, and this toolkit, whose kits the Mac's sbx builds). Mountless sandboxes clone
  the project into `/home/agent/workspace`, where the agent starts, and get work out with
  `git push`. A mounted checkout is treated as untrusted on the Mac: no Mac-side git or editor
  git integration in it while a sandbox writes to it.
- **No persistent storage**: no kit declares a `volume@1` or `host-mount@1`, so a sandbox's
  clone, agent sessions and worktrees live on its own disk and go with it. Local sbx keeps
  volumes after `sbx rm` with no way to remove one (docker/sbx-releases#842), and a host mount
  puts sandbox-written files on the Mac. One sandbox per project: re-running `sbox init` on it
  removes it (after a y/N listing anything not pushed), and the next `sbox <sandbox>` creates it
  afresh.
- **This toolkit runs from a stable clone** at `~/.sbox/toolkit`, outside every mounted
  directory and updated only after review (fetch, read the diff, fast-forward). Everyday
  sandboxes take their kits from it; test sandboxes use a dev checkout's kits through
  `SBOX_KITS`. `env.rememberHostCommands` stays off.
- **SSH: one `ssh-agent` per profile**, each with its own socket and key subset. sbx forwards
  the agent of whichever client last created, started or joined a sandbox, sandbox-wide, so
  `sbox` sets `SSH_AUTH_SOCK` before every create, start, attach or exec, and a sandbox always
  uses the same profile. No `ssh-add -c` confirmation (friction) and, for now, no key
  lifetime: a fixed `-t` counted from load time expired keys mid-session
  (`SBOX_KEY_LIFETIME` sets one).
- **Commit and tag signing over SSH** through the forwarded agent (`gpg.format ssh`); the
  private key never enters the VM. Official kits are reused rather than forked: `sbx/github-ssh`,
  `sbx/git-identity`, and upstream `examples/git-signing` vendored verbatim.
- **Network rules belong to the project that needs them** (a project kit with network policy),
  not global `sbx policy allow` rules. MCP is static: each project declares its servers, none
  by default.
- **Secrets the proxy cannot inject** (signed-request keys, passwords, TLS keys) may live in the
  VM, since network policy limits where they can go. Everything else stays on the host
  (proxy-injected headers, forwarded SSH agent, host-side MCP OAuth).
