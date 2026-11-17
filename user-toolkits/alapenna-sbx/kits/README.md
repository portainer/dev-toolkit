# alapenna-sbx kits

Docker Sandboxes [kits (v3)](https://github.com/docker/sandbox-kit-spec) layered on the
`opencode` workload. Each kit is a directory with a descriptor (`<name>.yaml`) and, when it ships
files, a companion `<name>.dockerfile`. sbx builds a local kit directory itself when a sandbox is
created from it; nothing is published.

Background and the reasons behind each choice are in [`../README.md`](../README.md#design-decisions).

## Kits

| Kit | What it adds | Args (default) | Runtime hosts |
|---|---|---|---|
| `claude-code` | Claude Code binary, claude.ai OAuth (tokens stay on the host), settings, session volumes | `version` (2.1.314), `model`, `reasoningEffort` | Anthropic API, platform, downloads |
| `opencode-config` | OpenCode default model, global instructions for OpenCode and Claude, persistent OpenCode data | `model` (`claude-agent/opus`), `smallModel` (`claude-agent/haiku`) | none |
| `python` | CPython (python-build-standalone) at `/opt/python`, uv | `pythonVersion` (3.14.10), `pbsRelease`, `uvVersion` | PyPI |
| `bun` | bun, bunx | `version` (1.4.4) | npm registry |
| `cc` | gcc, libc6-dev, pkg-config (apt at create) | none | none |
| `rust` | rustc, cargo, rustfmt, clippy (no rustup); requires `cc` | `version` (1.98.1) | crates.io |
| `swift` | Swift toolchain + its Debian libraries, python3; requires `cc` | `version` (6.4.2), `backtrace` | none |
| `git-signing` | **Vendored verbatim** from `docker/sandbox-kit-spec` `examples/git-signing` @ `06ac386` (sha256 `0d1fba64…1993`); don't edit, re-copy to update. Signs commits and tags with the agent's first key (bounded to `git` signatures). **Needs an agent**: go through `../bin/sbox` | none | none |
| `git-identity` | Asks sbx for the user's git name and email (`git-identity@1`, required), so signatures can show Verified on GitHub | none | none |

GitHub over SSH comes from Docker's published kit, used by reference rather than copied (in env
files, `- sbx/github-ssh:1.1.1` is enough; add the digest to pin):
`docker.io/sbx/github-ssh:1.1.1@sha256:134559cb65efb99c34544be05a9290abc3a800889be0c624f1806d4641c9458b`
(agent bounded to `git@github.com` logins, GitHub host keys from `api.github.com/meta` at install,
runtime `github.com`). Pair it with `git-signing`: the two agent grants merge into one.

`git-signing` signs with the **first key the agent lists**, i.e. the first key in the `sbox`
profile file: list the GitHub key first.

Version args are checked against the upstream checksum list (or signature) at build time, so a
version bump never needs a checksum edit.

Every sandbox that uses `claude-code` must blank the workload's API key placeholder, or Claude
Code prefers it over OAuth:

```sh
sbx create … -e ANTHROPIC_API_KEY= …        # env files: env: {ANTHROPIC_API_KEY: ""}
```

## One-time host setup: the builder

sbx builds kits by calling the host's `docker buildx` on the **current builder**, which must
export OCI (so not the plain `docker` driver). There is no Docker engine on the Mac: BuildKit runs
inside a long-lived sandbox, `kitbuilder`, reached over SSH.

```sh
brew install docker docker-buildx            # CLIs only, no engine
# Homebrew's buildx is a CLI plugin outside Docker's search path (formula caveat):
# ~/.docker/config.json needs "cliPluginsExtraDirs": ["$HOMEBREW_PREFIX/lib/docker/cli-plugins"]
# with $HOMEBREW_PREFIX expanded (/opt/homebrew on Apple silicon). Check: docker buildx version
sbx setup ssh                                # adds Host *.sbx to ~/.ssh/config
sbx create --name kitbuilder shell           # mountless; runs its own Docker daemon
docker buildx create --name sbx-kits-remote --driver docker-container ssh://kitbuilder.sbx --use
docker buildx inspect --bootstrap sbx-kits-remote
```

A stopped `kitbuilder` wakes up when buildx connects, so there is nothing to start by hand.

`kitbuilder` downloads through its own network policy. Allow the build-time hosts on that
sandbox only (re-run after `sbx policy reset`, which drops sandbox-scoped rules):

```sh
sbx policy allow network --sandbox kitbuilder \
  deb.debian.org,security.debian.org,downloads.claude.ai,github.com,release-assets.githubusercontent.com,objects.githubusercontent.com,static.rust-lang.org,download.swift.org,www.swift.org
```

If the frontend pull fails with `401 incorrect username or password`, the Mac's stored Docker Hub
credential is stale: `docker logout` (the frontend `docker/sandbox-kit:3` is public).

## Building and testing a kit

Run from this directory. sbx rebuilds a kit when its directory changes (cache keyed by source
hash and args) and reuses the cached build otherwise.

```sh
sbx create --name t1 -e ANTHROPIC_API_KEY= --kit ./claude-code --kit ./python opencode
sbx exec t1 -- sh -c 'python3 --version'
sbx rm t1
```

- **Use a new sandbox name per try**, or `sbx rm` the old one first: `sbx create` on an existing
  name errors and leaves the old sandbox (and its old kits) in place.
- **Kit args**: `--kit-arg kit.name=value` sets one kit's arg (`kit` is the directory name, e.g.
  `--kit-arg python.pythonVersion=3.12.16`); `--kit-arg name=value` sets it on every kit that
  declares it. Each arg combination is its own cached build.
- **Volumes** (`volume@1`) belong to the sandbox name: `sbx rm` + create under the same name keeps
  them (Claude sessions, OpenCode data and its `/connect` state).
- **Logs**: install hooks under `/var/log/sbx-kits/`, startup hooks in
  `/var/log/sbx-kit-startup.log`.

### When a build fails

`sbx create` truncates build errors. Build the kit directly for the full log (no sandbox is
created):

```sh
docker buildx build --builder sbx-kits-remote -f swift/swift.yaml swift \
  --output type=cacheonly --progress=plain 2>&1 | tail -40
```

A step that fails only under `sbx create` is often `kitbuilder` running out of space: its Docker
volume is 9.8 GB (`ssh kitbuilder.sbx df -h /var/lib/docker`). Free it with
`docker buildx prune --builder sbx-kits-remote`.

Builds sbx no longer uses are cleaned up after 7 days.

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
- **A tool kit's `agent-context` body is not merged into `AGENTS.md`/`CLAUDE.md`**: sbx writes
  it to `kits-agent-context/<kit>.md` beside them, for the agent to read on demand. Fine for tool
  notes; rules that must always apply go in a file the agent loads explicitly (see
  `opencode-config`).
- **`lifecycle` `files`** failed to create a file under a new `/etc` directory; write files from a
  root install hook instead.
- **Arg references** (`${{ kit.args.x }}`) are safe in `provides`, hook commands, `env:` and
  `buildArg:`; keep them out of `agent-context` text.

### Swift specifics

- SwiftPM's default **Swift Build** engine can't find `swiftc` in the sandbox (it probes
  `<cwd>/swiftc`). Use `--build-system native` for `swift build`, `swift test` and `swift run`.
- The sandbox kernel uses 16 KB pages, so the kit sets `SWIFT_BACKTRACE=enable=no` to silence the
  backtracer warning.
- The toolchain is 1.1 GB to download and 3.5 GB unpacked: any change to the `swift` kit takes
  several minutes to rebuild.
