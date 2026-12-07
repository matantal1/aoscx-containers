# ============================================================
# LibreSpeed (Go backend) — Aruba CX Speedtest Container
# Source:  https://github.com/librespeed/speedtest-go
# Target:  Aruba CX 6300 / 6400 (ARM64 / linux/arm64)
# Max size: 500 MiB  (this image is ~11 MiB)
#
# Single static Go binary with the web UI embedded:
#   - upload test: request body is discarded in memory (never touches disk)
#   - download test: 1 MiB random buffer generated in RAM at startup
#   - database_type="none": no telemetry/results written
# ============================================================

ARG SPEEDTEST_GO_VERSION=v1.1.6

# ---------- Stage 1: cross-compile natively on the build host (no QEMU) ----------
FROM --platform=$BUILDPLATFORM golang:1.25-alpine AS build
ARG SPEEDTEST_GO_VERSION
ARG TARGETOS
ARG TARGETARCH

RUN apk add --no-cache git && \
    git clone --depth=1 --branch "${SPEEDTEST_GO_VERSION}" \
        https://github.com/librespeed/speedtest-go /src

WORKDIR /src

# Branding: the web UI is embedded into the binary at compile time, so patch
# the page titles/headline before building.
ARG UI_TITLE="LibreSpeed on CX"
RUN sed -i "s|<title>LibreSpeed Example</title>|<title>${UI_TITLE}</title>|; s|<h1>LibreSpeed Example</h1>|<h1>${UI_TITLE}</h1>|" \
        web/assets/index-classic.html && \
    sed -i "s|<title>LibreSpeed - Free and Open Source Speedtest</title>|<title>${UI_TITLE}</title>|" web/assets/index-modern.html && \
    sed -i "s|<title>LibreSpeed</title>|<title>${UI_TITLE}</title>|" web/assets/index.html && \
    grep -q "<h1>${UI_TITLE}</h1>" web/assets/index-classic.html

RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -ldflags "-w -s" -trimpath -buildvcs=false -o /out/app/speedtest .

COPY settings.toml /out/app/settings.toml

# Aruba AOS-CX manifest + entry point (required by the switch container manager;
# see "Aruba CX Image Requirements" in DEPLOY.md).
# Generated here so the ARM64 stage needs no RUN instructions / emulation.
RUN mkdir -p /out/aruba && \
    printf '#!/bin/sh\ncd /app\nexec /app/speedtest -c /app/settings.toml\n' > /out/aruba/start.sh && \
    chmod 755 /out/aruba/start.sh /out/app/speedtest && \
    chmod 644 /out/app/settings.toml && \
    printf "manifest_version: '1'\nmetadata:\n  version: '2.1.0'\n  name: speedtest\n  description: LibreSpeed (Go) network speed test for Aruba CX switches\n  exec: /aruba/start.sh\n" > /out/aruba/manifest.yml

# ---------- Stage 2: minimal ARM64 runtime (needs /bin/sh for start.sh) ----------
FROM alpine:3.20 AS runtime
COPY --from=build /out/ /

# ============================================================
# Stage 3: Squash — collapses all layers into ONE.
# The switch has a layer limit; one layer avoids that entirely.
# ============================================================
FROM scratch
COPY --from=runtime / /
EXPOSE 8181
CMD ["/aruba/start.sh"]
