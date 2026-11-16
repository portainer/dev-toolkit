# syntax=docker/dockerfile:1
# Build stage only downloads files; the mixin itself is FROM scratch.
FROM debian:trixie-slim@sha256:a72b4433de1cf7d6bae0c4cee74d0547f58601a643b3375f070c51600d63b6b2 AS build
ARG CLAUDE_VERSION
ARG TARGETARCH
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates
# Anthropic's standalone native binary, fetched directly (install.sh would
# run `claude install`, which aborts under QEMU on arm64 cross-builds).
RUN case "$TARGETARCH" in \
      amd64) platform=linux-x64 ;; \
      arm64) platform=linux-arm64 ;; \
      *) echo "unsupported TARGETARCH: $TARGETARCH" >&2; exit 1 ;; \
    esac \
 && mkdir -p /out/usr/local/bin \
 && curl -fsSL "https://downloads.claude.ai/claude-code-releases/${CLAUDE_VERSION}/${platform}/claude" \
      -o /out/usr/local/bin/claude

# Docker's desktop-app hook (Stop/Notification/statusLine forwarding), from
# docker/sandbox-kit-spec examples/claude-mixin. No-op without the app.
COPY scripts/sbx-agent-hook.sh /out/usr/local/bin/sbx-claude-hook
RUN chmod 0755 /out/usr/local/bin/claude /out/usr/local/bin/sbx-claude-hook \
 && chown -R 0:0 /out/usr/local

FROM scratch
COPY --from=build /out /
