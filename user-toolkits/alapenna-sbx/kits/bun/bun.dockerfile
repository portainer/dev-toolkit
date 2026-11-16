# syntax=docker/dockerfile:1
# Build stage only downloads and verifies files; the mixin itself is FROM
# scratch.
FROM debian:trixie-slim@sha256:a72b4433de1cf7d6bae0c4cee74d0547f58601a643b3375f070c51600d63b6b2 AS build
ARG TARGETARCH
ARG BUN_VERSION
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl ca-certificates unzip
SHELL ["/bin/sh", "-eu", "-c"]
WORKDIR /tmp/dl

# bun -> /usr/local/bin (bun, bunx). The x64 build needs AVX2 (Apple
# silicon hosts use the aarch64 build).
RUN case "$TARGETARCH" in amd64) a=x64 ;; arm64) a=aarch64 ;; *) exit 1 ;; esac \
 && f="bun-linux-${a}.zip" \
 && base="https://github.com/oven-sh/bun/releases/download/bun-v${BUN_VERSION}" \
 && curl -fsSL "$base/SHASUMS256.txt" -o bun.sums \
 && curl -fsSL "$base/$f" -o "$f" \
 && grep "  $f\$" bun.sums | sha256sum -c - \
 && unzip -q "$f" \
 && mkdir -p /out/usr/local/bin \
 && install -m 0755 "bun-linux-${a}/bun" /out/usr/local/bin/bun \
 && ln -sf bun /out/usr/local/bin/bunx \
 && chown -R 0:0 /out

FROM scratch
COPY --from=build /out /
