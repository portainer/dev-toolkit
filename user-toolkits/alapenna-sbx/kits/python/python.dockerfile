# syntax=docker/dockerfile:1
# Build stage only downloads and verifies files; the mixin itself is FROM
# scratch. Targets follow the opencode workload's PATH (/opt/python/bin,
# /usr/local/bin), so the mixin sets no env.
FROM debian:trixie-slim@sha256:a72b4433de1cf7d6bae0c4cee74d0547f58601a643b3375f070c51600d63b6b2 AS build
ARG TARGETARCH
ARG PYTHON_VERSION
ARG PBS_RELEASE
ARG UV_VERSION
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl ca-certificates
SHELL ["/bin/sh", "-eu", "-c"]
WORKDIR /tmp/dl

# CPython from python-build-standalone (pip, venv, ensurepip and headers
# included) -> /opt/python.
RUN case "$TARGETARCH" in amd64) a=x86_64 ;; arm64) a=aarch64 ;; *) exit 1 ;; esac \
 && f="cpython-${PYTHON_VERSION}+${PBS_RELEASE}-${a}-unknown-linux-gnu-install_only_stripped.tar.gz" \
 && base="https://github.com/astral-sh/python-build-standalone/releases/download/${PBS_RELEASE}" \
 && curl -fsSL "$base/SHA256SUMS" -o pbs.sums \
 && curl -fsSL "$base/$(echo "$f" | sed 's/+/%2B/')" -o "$f" \
 && grep "  $f\$" pbs.sums | sha256sum -c - \
 && mkdir -p /out/opt \
 && tar -xzf "$f" -C /out/opt \
 && ln -sf python3 /out/opt/python/bin/python

# uv -> /usr/local/bin (uv, uvx).
RUN case "$TARGETARCH" in amd64) a=x86_64 ;; arm64) a=aarch64 ;; *) exit 1 ;; esac \
 && f="uv-${a}-unknown-linux-gnu.tar.gz" \
 && base="https://github.com/astral-sh/uv/releases/download/${UV_VERSION}" \
 && curl -fsSL "$base/$f.sha256" -o uv.sum \
 && curl -fsSL "$base/$f" -o "$f" \
 && echo "$(cut -d' ' -f1 uv.sum)  $f" | sha256sum -c - \
 && tar -xzf "$f" \
 && mkdir -p /out/usr/local/bin \
 && install -m 0755 "uv-${a}-unknown-linux-gnu/uv" "uv-${a}-unknown-linux-gnu/uvx" /out/usr/local/bin/

# uv uses the interpreter above instead of downloading its own (no GitHub
# access at runtime). A project needing another version can still run
# `uv python install` once github.com is allowed for it.
RUN mkdir -p /out/etc/uv \
 && printf '%s\n' 'python-preference = "system"' 'python-downloads = "manual"' > /out/etc/uv/uv.toml

RUN chown -R 0:0 /out

FROM scratch
COPY --from=build /out /
