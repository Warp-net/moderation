# Build environment for the linux/* and windows/* archives in native/lib.
# The same image serves every Linux architecture (docker --platform picks it);
# Windows targets are cross-compiled with mingw-w64 from it.
FROM debian:trixie@sha256:3cda3ca472ce45507a5109c6a3907093e24d9ae67d55954c9a07a45665dafba2

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        build-essential cmake git ca-certificates libssl-dev \
        g++-mingw-w64-x86-64-posix gcc-mingw-w64-x86-64-posix \
    && rm -rf /var/lib/apt/lists/* \
    && git config --system --add safe.directory '*'
