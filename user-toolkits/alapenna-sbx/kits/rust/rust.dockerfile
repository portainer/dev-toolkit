# syntax=docker/dockerfile:1
# Build stage only downloads, verifies and unpacks; the mixin itself is FROM
# scratch. The standalone installer (no rustup) puts rustc, cargo, rustfmt
# and clippy in /usr/local. Without rustup, a repo's rust-toolchain.toml is
# not enforced: pin the same version through the kit arg.
FROM debian:trixie-slim@sha256:a72b4433de1cf7d6bae0c4cee74d0547f58601a643b3375f070c51600d63b6b2 AS build
ARG TARGETARCH
ARG RUST_VERSION
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl ca-certificates xz-utils
SHELL ["/bin/sh", "-eu", "-c"]
WORKDIR /tmp/dl

RUN case "$TARGETARCH" in amd64) a=x86_64 ;; arm64) a=aarch64 ;; *) exit 1 ;; esac \
 && n="rust-${RUST_VERSION}-${a}-unknown-linux-gnu" \
 && curl -fsSL "https://static.rust-lang.org/dist/$n.tar.xz.sha256" -o rust.sum \
 && curl -fsSL "https://static.rust-lang.org/dist/$n.tar.xz" -o "$n.tar.xz" \
 && echo "$(cut -d' ' -f1 rust.sum)  $n.tar.xz" | sha256sum -c - \
 && tar -xJf "$n.tar.xz" \
 && "./$n/install.sh" --prefix=/out/usr/local --without=rust-docs --disable-ldconfig \
 && rm -rf /out/usr/local/share/doc \
 && chown -R 0:0 /out

FROM scratch
COPY --from=build /out /
