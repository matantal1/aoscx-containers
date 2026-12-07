# LibreSpeed (Go) — Aruba CX Deployment Guide

> For an overview of the application, the recommended switch config, caveats
> and recommendations, start with **[README.md](README.md)**. This guide covers
> build and deployment steps, image requirements, and troubleshooting.

## Overview

This container runs a self-hosted [LibreSpeed](https://github.com/librespeed/speedtest-go)
network speed test on an HPE Aruba CX switch, using the official **Go backend**
(`speedtest-go`). Users on the network open a browser to the switch
IP and run download/upload/ping tests against the switch itself.

| Switch | Chipset | Max Image | This Image |
|--------|---------|-----------|------------|
| 6300   | ARM64   | 500 MiB   | ~11 MiB ✓  |
| 6400   | ARM64   | 500 MiB   | ~11 MiB ✓  |

### Why the Go backend (no disk I/O)

Compared with LibreSpeed's PHP + nginx backend, the Go backend runs as one static
binary, never writes to disk during a test, and is a much smaller image:

- **Upload:** the request body is read in memory and discarded
- **Download:** a 1 MiB random buffer is generated in RAM at start-up and reused
- **Results:** `database_type="none"`, so no telemetry or result files are written
- **Web UI:** embedded in the binary, so no asset files are read from disk

---

## Aruba CX Image Requirements

What the AOS-CX container manager needs to download, load and start the image,
and how this build satisfies each requirement. `build.sh` checks all of them
automatically (step 3/4) and fails the build if any is missing.

| # | Requirement | This image |
|---|-------------|------------|
| 1 | **Archive format:** an *uncompressed* `docker save`-format tar (`manifest.json` + OCI `index.json`/`oci-layout` + `blobs/`) | `speedtest.tar` from `buildx --output type=docker` |
| 2 | **Served over plain HTTP.** HTTPS is not supported by the container framework | Image server / `python3 -m http.server` on port 8000 |
| 3 | **Architecture:** `linux/arm64` for 6300/6400/8360 (`x86_64` for 8320/8325/9300/10000) | `arm64`, Go binary is `aarch64` |
| 4 | **Size:** ≤ 500 MiB on ARM platforms (1000 MiB on most x86 platforms) | ~12 MiB |
| 5 | **`/aruba/manifest.yml`** must exist in the image filesystem | Present |
| 6 | The manifest's **`exec`** must point to a file inside the image. Otherwise `show container` reports `Manifest status reason: 'exec' file not found in container` | `exec: /aruba/start.sh` |
| 7 | **`/aruba/start.sh`** is executable, starts the service in the **foreground**, and does not need an interactive TTY | Mode `755`, `exec /app/speedtest ...` |
| 8 | Image needs a shell for the `#!/bin/sh` entry point | Alpine busybox `/bin/sh` |
| 9 | **Unsigned** self-built images need `allow-unsigned` on `image-location` (not available in enhanced secure mode) | Used in the config below |
| 10 | Exactly **one** image in the archive: no buildx provenance/SBOM attestation manifests | Built with `--provenance=false --sbom=false` |
| 11 | **Docker v2 media types** (`application/vnd.docker.distribution.manifest.v2+json`). Not confirmed as required, because Docker 25 on the switch accepts OCI too. This matches previously deployed images | Built with `oci-mediatypes=false` |
| 12 | **Single layer** (squashed). Not required by the HPE guide, but it keeps the archive small and simple | Final `FROM scratch` + `COPY --from=runtime / /` |

### Manifest file (`/aruba/manifest.yml`)

```yaml
manifest_version: '1'
metadata:
  version: '2.1.0'          # shown as "Image version" in show container
  name: speedtest
  description: LibreSpeed (Go) network speed test for Aruba CX switches
  exec: /aruba/start.sh     # endpoint the container manager executes
```

### Entry point (`/aruba/start.sh`)

```sh
#!/bin/sh
cd /app
exec /app/speedtest -c /app/settings.toml
```

The image `CMD` is also `/aruba/start.sh`, so it runs the same way under plain
`docker run`.

### Expected archive layout

```
speedtest.tar
├── manifest.json        # docker-save manifest: Config, RepoTags [speedtest:2.1.0], 1 Layer
├── index.json           # OCI index: exactly 1 manifest, mediaType application/vnd.docker.distribution.manifest.v2+json
├── oci-layout
└── blobs/sha256/        # 3 blobs: image manifest, config (arm64), 1 layer
```

Inspect an archive yourself:

```bash
tar -xOf speedtest.tar manifest.json; echo
tar -tf speedtest.tar
```

> **Source:** HPE's [*AOS-CX 10.16 Containers Guide*](https://arubanetworking.hpe.com/techdocs/AOS-CX/10.16/PDF/containers.pdf) (supported
> platforms and size limits, HTTP-only `image-location`, `allow-unsigned`,
> manifest `exec` errors). The `/aruba` file layout and the archive format were
> confirmed by deploying this image on a CX 6300.
>
> **Why not `docker save`?** It produces the same archive format, but on
> Docker Desktop, saving from the local image store also bundles provenance
> referrer manifests that Docker attaches to the image. Exporting directly from
> buildx avoids them.

---

## Step 1 — Build the Container Image

On any x86 or ARM Linux/Mac machine with Docker (buildx) and internet access:

```bash
cd speedtest/

chmod +x build.sh
./build.sh
```

This will:
1. Clone `librespeed/speedtest-go` (pinned to `v1.1.6`) during the build
2. Cross-compile a static ARM64 Go binary natively (no QEMU needed)
3. Package it on a minimal Alpine base, squashed into a single layer
4. Export it as an uncompressed `speedtest.tar`
5. Verify the tar against the [Aruba CX image requirements](#aruba-cx-image-requirements)
6. Start a Python HTTP server on port 8000

To build a different upstream release:

```bash
SPEEDTEST_GO_VERSION=v1.1.7 ./build.sh
```

Keep the HTTP server running while the switch downloads the image.

Alternatively, serve the folder with the [HPEN image server](../HPEN-image-server)
container (no need to keep `build.sh` running):

```bash
docker build -t hpen-image-server ../HPEN-image-server
docker run -d --name hpen-image-server --restart unless-stopped \
    -p 8000:8000 -v "$PWD:/srv/images:ro" hpen-image-server
```

---

## Step 2 — Deploy to the Switch

SSH into the switch:

```
switch# config
switch(config)# container speedtest
```

### 2a. Set the image URL

```
switch(config-container-speedtest)# image-location http://<BUILD-SERVER-IP>:8000/speedtest.tar vrf default allow-unsigned
```

### 2b. Expose the web UI port

The server listens on **8181** inside the container.

```
switch(config-container-speedtest)# network vrf default
switch(config-container-network-vrf-default)# port-map host-port 8181 container-port 8181 protocol tcp
switch(config-container-network-vrf-default)# exit
```

### 2c. Resource limits (recommended)

```
switch(config-container-speedtest)# restrict cpu 20
switch(config-container-speedtest)# restrict memory 512
```

- **CPU 20%** is the maximum the CX 6300 accepts (`maxCPU: 20` in the switch
  log). The speedtest process uses only ~10% during a 500 Mbps upload. The
  upload ceiling comes from CoPP and kernel packet processing outside the
  container, so this limit doesn't cap results (see
  [Performance Limits](#performance-limits-measured-on-cx-6300-aos-cx-4-core-arm-cpu)).
- **Memory 512 MB** leaves ample headroom. Measured use is ~10–35 MiB.

### 2d. (Optional) Override settings via environment variables

Any key in `settings.toml` can be overridden with `SPEEDTEST_<KEY>`:

```
switch(config-container-speedtest)# env SPEEDTEST_LISTEN_PORT value 8181
```

If you change the port, update the `port-map` to match.

### 2e. Enable the container

```
switch(config-container-speedtest)# enable
switch(config-container-speedtest)# end
```

### 2f. Verify

```
switch# show container speedtest
switch# show container speedtest logs
```

Expected log line: `Starting backend server on :8181`

---

## Step 3 — Run a Speed Test

Open a browser on a host that can reach the switch IP in VRF `default`:

```
http://<SWITCH-IP>:8181/
```

Click **Start** to run a full download, upload, and ping test against the switch.

---

## Container Details

| Component   | Details                                         |
|-------------|-------------------------------------------------|
| Backend     | `speedtest-go` v1.1.6 (static Go binary)        |
| Base image  | `alpine:3.20` (only needed for `/bin/sh`)       |
| Config      | `/app/settings.toml`                            |
| Port        | 8181/tcp                                        |
| Layers      | 1 (squashed)                                    |
| Source      | github.com/librespeed/speedtest-go              |

### Endpoints served

| URL                         | Purpose                        |
|-----------------------------|--------------------------------|
| `http://<IP>:8181/`         | Speed test web UI (classic)    |
| `/?design=new`              | Modern UI design               |
| `/backend/garbage.php`      | Download test (sends data)     |
| `/backend/empty.php`        | Upload test (discards data)    |
| `/backend/getIP.php`        | Returns client IP info         |

The `.php` paths are compatibility routes handled by the Go binary — there is no PHP.

---

## Complete Switch Configuration Example

```
container speedtest
    enable
    image-location http://192.168.1.100:8000/speedtest.tar vrf default allow-unsigned
    restrict cpu 20
    restrict memory 512
    network vrf default
        port-map host-port 8181 container-port 8181 protocol tcp
        exit
```

---

## Updating / Removing

To pull a rebuilt image, remove and re-add the image location:

```
switch(config-container-speedtest)# no image-location
switch(config-container-speedtest)# image-location http://<BUILD-SERVER-IP>:8000/speedtest.tar vrf default allow-unsigned
```

```
! Temporarily disable (config preserved)
switch(config-container-speedtest)# no enable

! Remove completely
switch(config)# no container speedtest
```

---

## Performance Limits (measured on CX 6300, AOS-CX, 4-core ARM CPU)

The speed test measures network performance between a client and the switch
hosting the container, for example at a small site with no server to test
against. Because the switch itself is the endpoint, the test traffic is handled
by the switch CPU. This doesn't limit downloads, but upload results depend on
CoPP:

| Direction | Limit | Cause |
|-----------|-------|-------|
| Download (switch → client) | ~line rate | Traffic leaving the CPU is not CoPP-limited |
| Upload, default CoPP | **~50 Mbps** | CoPP `default` class: `rate 4225 pps`, `burst 528`. 4225 pps × 1500 B ≈ 50 Mbps, and ~10% of packets were dropped |
| Upload, CoPP raised | **~500 Mbps** | One CPU core saturated by kernel packet processing (`si` ≈ 30% total = 1 of 4 cores, `ksoftirqd/0` at the top). The `speedtest` process uses only ~10% CPU |

Upload traffic is addressed to the switch's own IP, so the hardware sends every
packet up to the CPU, where CoPP limits it. To check, watch the drop counters
during an upload:

```
switch# clear copp-policy statistics
switch# show copp-policy statistics non-zero     ! "Class: default ... packets dropped" rising
```

Raise the `default` class while testing. Burst is limited to `1-9999` packets:

```
switch(config)# copp-policy default
switch(config-copp)# default-class priority 2 rate 45000 burst 8000   ! ~500 Mbps; more gains nothing
```

Revert afterwards to restore CPU protection (factory values):

```
switch(config-copp)# default-class priority 2 rate 4225 burst 528
```

The `default` class covers **all** unclassified traffic sent to the CPU, so a
high permanent value weakens the switch's protection against CPU floods.

---

## Troubleshooting

| Symptom | Likely cause | Fix |
|---------|-------------|-----|
| Browser can't connect | Port not mapped | Add `port-map host-port 8181 container-port 8181 protocol tcp` |
| Upload capped at ~50 Mbps, download fine | CoPP `default` class rate limit | Raise it temporarily; see [Performance Limits](#performance-limits-measured-on-cx-6300-aos-cx-4-core-arm-cpu) |
| Upload capped at ~500 Mbps with CoPP raised | One CPU core saturated by kernel packet processing | Expected ceiling for upload. Download is not affected |
| `write: broken pipe` errors in logs | Browser aborts download streams when the timed test ends | Harmless — expected at the end of each download phase |
| Download slower than expected | Client side (Wi-Fi, VM, browser), or the client's path to the switch | Test from a wired client to set a baseline, then compare |
| Container won't start | Check `show container speedtest logs` | Usually a missing port mapping or wrong image URL |
| `acquire failed` / stuck in `acquiring` | Switch can't fetch or load the image | `ping <BUILD-SERVER-IP> vrf default`, make sure the URL ends in `.tar` (uncompressed), and check the server is still running |
| `Failure to configure image location: Invalid URL` with a GitHub URL | The switch accepts plain `http://` URLs only; GitHub release links are HTTPS with redirects | Download the `.tar` and host it on a local HTTP server (see the [TL;DR](README.md#tldr)) |
| `acquire failed` + `Image status: unpack failed`; log shows `Response from image load \| Response:` (empty) and `Failed to load Docker image ... image name is not found` | The image downloaded, but the switch's internal Docker service couldn't load it | Reboot the switch (recommended) or restart its Docker service as a workaround. See [Switch-side Docker problems](#switch-side-docker-problems) |
| `deploy failed`: `failed to configure network isolation for VRF '<vrf>'`; log shows `Failed to apply container-mgmt iptables rules. retval = 256` | The switch couldn't apply its container network rules | Reboot the switch. See [Switch-side Docker problems](#switch-side-docker-problems) |
| `Manifest status: error` | `/aruba/manifest.yml` missing or `exec` target missing | Rebuild with `build.sh`; its verification step catches this before deployment |

### Switch-side Docker problems

> ⚠️ **Notice:** making changes to the switch's underlying operating system
> through `start-shell` is **at your own responsibility** and is not a normal
> AOS-CX procedure. The **recommended fix for the issues below is to reboot the
> switch** in a maintenance window. Contact HPE Aruba Networking support (TAC)
> if a problem comes back.

These issues were seen on a CX 6300 running the AOS-CX 10.16 branch. They are
**not** caused by the image.

**1. Image acquire fails: `unpack failed` / `image name is not found`.** The
image downloads, but the switch's internal Docker service can't load it. The
log shows an empty `Response from image load`.

- **Recommended:** reboot the switch, then re-trigger the download
  (`no image-location` + `image-location ...`).
- **Workaround if a reboot isn't possible:** restart the switch's Docker service.
  Do this only when no other containers are running on the switch. In
  `start-shell`:

  ```bash
  sudo systemctl restart docker
  ```

  Then re-trigger the download. On success, the log shows
  `Response from image load | Response: Image loaded; refs: speedtest:2.1.0`.

**2. Deploy fails: `failed to configure network isolation for VRF '<vrf>'`.**
The log shows `Failed to apply container-mgmt iptables rules. retval = 256`. The
switch couldn't apply its container network rules, possibly because rules from
an earlier container deployment were still present.

- **Recommended:** reboot the switch. Then redeploy the container with
  `no enable` and `enable` in the container context.