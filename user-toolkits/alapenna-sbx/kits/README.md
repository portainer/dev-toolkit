# alapenna-sbx kits

Docker Sandboxes [kits (v3)](https://github.com/docker/sandbox-kit-spec) layered on the
`opencode` workload. Each kit is a directory with a descriptor (`<name>.yaml`) and, when it ships
files, a companion `<name>.dockerfile`. sbx builds a local kit directory itself when a sandbox is
created from it; nothing is published.

Background and the reasons behind each choice are in [`../README.md`](../README.md#design-decisions).

## Kits

| Kit | What it adds | Args (default) | Runtime hosts |
|---|---|---|---|
| `claude-code` | Claude Code binary, claude.ai OAuth (tokens stay on the host), settings | `version` (2.1.314), `model`, `reasoningEffort` | Anthropic API, platform, downloads |
| `opencode-config` | OpenCode default model, global instructions inline in OpenCode's and Claude's profiles (needs sbx ≥ 0.55), TUI defaults in `cli.json` (theme `orng`, sidebar hidden; TUI changes win) | `model` (`claude-agent/opus`), `smallModel` (`claude-agent/haiku`) | none |
| `python` | CPython (python-build-standalone) at `/opt/python`, uv | `pythonVersion` (3.14.10), `pbsRelease`, `uvVersion` | PyPI |
| `bun` | bun, bunx | `version` (1.4.4) | npm registry |
| `cc` | gcc, libc6-dev, pkg-config (apt at create) | none | none |
| `go` | Go at `/usr/local/go`, `GOPATH=/go`, `GOTOOLCHAIN=local` | `version` (1.27.4) | Go module proxy, sumdb |
| `shellcheck` | ShellCheck (apt at create) | none | none |
| `rust` | rustc, cargo, rustfmt, clippy (no rustup); requires `cc` | `version` (1.98.1) | crates.io |
| `swift` | Swift toolchain + its Debian libraries, python3; requires `cc` | `version` (6.4.2), `backtrace` | none |
| `git-signing` | **Vendored verbatim** from `docker/sandbox-kit-spec` `examples/git-signing` @ `06ac386` (sha256 `0d1fba64…1993`); don't edit, re-copy to update. Signs commits and tags with the agent's first key (bounded to `git` signatures). **Needs an agent**: go through `../bin/sbox` | none | none |

GitHub over SSH comes from Docker's published kit, used by reference rather than copied (in env
files, `- sbx/github-ssh:1.1.1` is enough; add the digest to pin):
`docker.io/sbx/github-ssh:1.1.1@sha256:134559cb65efb99c34544be05a9290abc3a800889be0c624f1806d4641c9458b`
(agent bounded to `git@github.com` logins, GitHub host keys from `api.github.com/meta` at install,
runtime `github.com`). Pair it with `git-signing`: the two agent grants merge into one.

`git-signing` signs with the **first key the agent lists**, i.e. the first key in the `sbox`
profile file: list the GitHub key first.

## Using the kits from a project

Env files never hold a path to this directory. They name kits through the `kits` env arg, which
`../bin/sbox` sets to this directory (`sbx env run --env-arg kits=…`):

```yaml
args:
  kits:
    required: true
kits:
  - source: ${{ env.args.kits }}/python
    args: {pythonVersion: "3.12.16"}
```

The personal base (agent, `claude-code`, `opencode-config`, `git-signing`, Docker's published
`sbx/github-ssh` and `sbx/git-identity`, the `ANTHROPIC_API_KEY` blank, static MCP) is `../sbxenv.personal.yaml`, which `sbox` passes before the
project's file (`sbx env run <personal base> <project file>`), so project files list only their
toolchains and own kits. Use `sbox env <sandbox> plan|create|rm` for the other `sbx env` commands,
which need the same files.
Editing a kit here takes effect at the project's next sandbox create.

Version args are checked against the upstream checksum list (or signature) at build time, so a
version bump never needs a checksum edit.

Every sandbox that uses `claude-code` must blank the workload's API key placeholder, or Claude
Code prefers it over OAuth:

```sh
sbx create … -e ANTHROPIC_API_KEY= …        # env files: env: {ANTHROPIC_API_KEY: ""}
```

## The builder

sbx builds kits that have a Dockerfile in its own builder sandbox, `sbx-kit-builder`, which it
creates on first use and manages itself. Kits without a Dockerfile (`cc`, `opencode-config`,
`git-signing`) are packed by sbx directly. **The Mac needs no Docker CLI,
buildx or engine.**

Until it's in the shell profile, select the builder per command:

```sh
SBX_KIT_BUILDER=sandbox sbx create …
```

Without it, sbx uses the host's `docker buildx` while one exists (today OrbStack's, which the
old `kitbuilder` setup relied on).

```sh
sbx kit builder status        # running or not, cache state
sbx kit builder rm            # drop the builder and its build cache (recreated on next build)
```

The builder brings its own build-time network (Debian mirrors and GitHub downloads worked with
no allow rules from us). Runtime and install-hook hosts still come from each kit's
`network-policy@1`.

## Building and testing a kit

Run from this directory. sbx rebuilds a kit when its directory changes (cache keyed by source
hash and args) and reuses the cached build otherwise.

```sh
SBX_KIT_BUILDER=sandbox sbx create --name t1 --static-mcp none -e ANTHROPIC_API_KEY= \
  --kit ./claude-code --kit ./python opencode
sbx exec t1 -- sh -c 'python3 --version'
sbx rm t1
```

- **Use a new sandbox name per try**, or `sbx rm` the old one first: `sbx create` on an existing
  name errors and leaves the old sandbox (and its old kits) in place.
- **Kit args**: `--kit-arg kit.name=value` sets one kit's arg (`kit` is the directory name, e.g.
  `--kit-arg python.pythonVersion=3.12.16`); `--kit-arg name=value` sets it on every kit that
  declares it. Each arg combination is its own cached build.
- **No volumes**: these kits declare no `volume@1` (or `host-mount@1`). Everything lives on the
  sandbox's disk: it survives stop/start, and `sbx rm` or a recreate removes it (Claude sessions,
  OpenCode data, worktrees and `/connect` state). See "Writing kits" for why.
- **Logs**: install hooks under `/var/log/sbx-kits/`, startup hooks in
  `/var/log/sbx-kit-startup.log`.

### When a build fails

With the sandbox builder, `sbx create` prints the full BuildKit log inline. If space runs out,
`sbx kit builder rm` reclaims the cache. Builds sbx no longer uses are cleaned up after 7 days.

## Writing kits: what we learned

- **`provides` needs a version**: `name@version`, or a top-level `version:` for kits with no
  natural one (`cc`).
- **Final stage `FROM scratch`**, with a `debian:trixie-slim` build stage pinned by digest that
  only downloads and verifies. `dhi.io` images refuse anonymous pulls.
- **Debian packages can't ride in the overlay**: install them from an install hook as root. The
  workload's apt sources are `deb.debian.org` and `dhi.io` over **http (port 80)**; open them in
  `network-policy@1`'s `install` phase only.
- **Install binaries where the workload's `PATH` already looks** (`/usr/local/bin`,
  `/usr/local/go/bin`, `/opt/python/bin`) so the kit sets no env.
- **Hooks see only the env they declare**: use absolute paths (`/home/agent/...`), not `$HOME`.
- **Don't overwrite shared config files**: the workload merges the MCP gateway into
  `~/.config/opencode/opencode.json` at every start, so kits merge with `jq` too.
- **A tool kit's `agent-context` body is not merged into `AGENTS.md`/`CLAUDE.md` by default**:
  sbx writes it to `kits-agent-context/<kit>.md` beside them, for the agent to read on demand
  (progressive delivery). Fine for tool notes. Rules that must always apply use a single
  required `agent-context@2` with `delivery: inline` (sbx ≥ 0.55), which puts the body directly
  in every profile (see `opencode-config`). Tool kits keep the optional `@1` + `@2` pair; the two
  compose with an inline `@2` (checked 2026-11-30).
- **`lifecycle` `files`** failed to create a file under a new `/etc` directory; write files from a
  root install hook instead.
- **Arg references** (`${{ kit.args.x }}`) are safe in `provides`, hook commands, `env:` and
  `buildArg:`; keep them out of `agent-context` text.
- **Don't declare `volume@1`**: local sbx keeps block volumes after `sbx rm`, keyed on sandbox
  name, kit source and path, and has no command to remove one (`sbx volume` is cloud-only;
  docker/sbx-releases#842, sbx v0.55). Every test sandbox or kit-path change leaves one behind,
  holding whatever it stored (agent sessions included), until a full `sbx reset`. A volume with
  no `size` gets 512m. `host-mount@1` is removable but puts sandbox-written files on the Mac,
  shared by every sandbox using the kit unless the env file binds a directory (`mounts:`).

### Swift specifics

- SwiftPM's default **Swift Build** engine can't find `swiftc` in the sandbox (it probes
  `<cwd>/swiftc`). Use `--build-system native` for `swift build`, `swift test` and `swift run`.
- The sandbox kernel uses 16 KB pages, so the kit sets `SWIFT_BACKTRACE=enable=no` to silence the
  backtracer warning.
- The toolchain is 1.1 GB to download and 3.5 GB unpacked: any change to the `swift` kit takes
  several minutes to rebuild.
