# syntax=docker/dockerfile:1
# Build stage only downloads and verifies files; the mixin itself is FROM
# scratch. Target /usr/local/go is already on the opencode workload's PATH.
FROM debian:trixie-slim@sha256:a72b4433de1cf7d6bae0c4cee74d0547f58601a643b3375f070c51600d63b6b2 AS build
ARG TARGETARCH
ARG GO_VERSION
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl ca-certificates jq
SHELL ["/bin/sh", "-eu", "-c"]
WORKDIR /tmp/dl

# Official tarball, checked against the sha256 published in go.dev's index
# (include=all also lists releases older than the current two).
RUN f="go${GO_VERSION}.linux-${TARGETARCH}.tar.gz" \
 && curl -fsSL 'https://go.dev/dl/?mode=json&include=all' -o index.json \
 && sum=$(jq -r --arg f "$f" '.[].files[] | select(.filename == $f) | .sha256' index.json) \
 && [ -n "$sum" ] \
 && curl -fsSL "https://dl.google.com/go/$f" -o "$f" \
 && echo "$sum  $f" | sha256sum -c - \
 && mkdir -p /out/usr/local \
 && tar -xzf "$f" -C /out/usr/local

# Defaults for every go command, without env vars: GOPATH on the workload's
# PATH, and no runtime toolchain downloads.
RUN env=/out/usr/local/go/go.env \
 && grep -q '^GOTOOLCHAIN=' "$env" \
 && sed -i 's/^GOTOOLCHAIN=.*/GOTOOLCHAIN=local/' "$env" \
 && printf '%s\n' 'GOPATH=/go' >> "$env"

RUN chown -R 0:0 /out

FROM scratch
COPY --from=build /out /
