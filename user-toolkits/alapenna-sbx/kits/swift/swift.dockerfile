# syntax=docker/dockerfile:1
# Build stage only downloads, verifies and unpacks; the mixin itself is FROM
# scratch. The official Debian 13 toolchain tarball is verified with the
# swift.org signing keys and unpacked into /usr/local (it is relocatable).
# swift.org serves all-keys.asc gzip-compressed without Content-Encoding, so
# curl stores the gzip bytes: `gzip -dcf` decompresses (or passes plain text).
FROM debian:trixie-slim@sha256:a72b4433de1cf7d6bae0c4cee74d0547f58601a643b3375f070c51600d63b6b2 AS build
ARG TARGETARCH
ARG SWIFT_VERSION
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl ca-certificates gnupg
SHELL ["/bin/sh", "-eu", "-c"]
WORKDIR /tmp/dl

RUN case "$TARGETARCH" in amd64) d=debian13; s="" ;; arm64) d=debian13-aarch64; s=-aarch64 ;; *) exit 1 ;; esac \
 && tag="swift-${SWIFT_VERSION}-RELEASE" \
 && f="${tag}-debian13${s}.tar.gz" \
 && base="https://download.swift.org/swift-${SWIFT_VERSION}-release/${d}/${tag}" \
 && export GNUPGHOME=/tmp/dl/gnupg && mkdir -m 700 "$GNUPGHOME" \
 && curl -fsSL https://www.swift.org/keys/all-keys.asc -o keys.asc \
 && gzip -dcf keys.asc | gpg --batch --import \
 && curl -fsSL "$base/$f.sig" -o "$f.sig" \
 && curl -fsSL "$base/$f" -o "$f" \
 && gpg --batch --verify "$f.sig" "$f" \
 && mkdir -p /out/usr/local \
 && tar -xzf "$f" -C /out/usr/local --strip-components=2 \
 && rm "$f" \
 && chown -R 0:0 /out

FROM scratch
COPY --from=build /out /
