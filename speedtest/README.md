# Speedtest container for HPE Aruba Networking CX

A browser-based network speed test that runs **inside an AOS-CX access or
aggregation switch** as a container. It is meant for **small sites with no
servers to run a speed test against**. The switch becomes the test endpoint, so
you can measure network performance **from a client to the access or
aggregation layer** with only a browser.

Users open `http://<SWITCH-IP>:8181/`, click **Start**, and get ping, jitter,
download and upload results between their device and the switch.

| | |
|---|---|
| Application | [LibreSpeed](https://github.com/librespeed/speedtest) web UI + [speedtest-go](https://github.com/librespeed/speedtest-go) backend `v1.1.6` |
| License | LGPL-3.0 (upstream LibreSpeed). This repo only packages it. See [Third-party software](#third-party-software) |
| Image | `speedtest:2.1.0`, `linux/arm64`, single layer, **~11 MiB** |
| Port | `8181/tcp` |
| Tested on | Aruba CX 6300 running the **AOS-CX 10.16** branch (switch Docker 25.0.2), VRF `default` |
| Pre-built image | [Releases](https://github.com/matantal1/aoscx-containers/releases) → `speedtest.tar` |

- **[DEPLOY.md](DEPLOY.md)**: step-by-step build, deployment, image requirements and troubleshooting
- **[../HPEN-image-server](../HPEN-image-server/)**: serves the image to the switch over HTTP

---

## TL;DR

**What it's for:** testing network performance from a client to the
**access or aggregation switch** at sites where no server is available for
speed tests. The switch hosts the test, so you only need a browser. It's best
used to check **download speed**, latency/jitter and reachability over the
client's path: cabling, access port, and the links up to that switch.

> ⚠️ **Upload results are capped.** With the switch's factory CoPP policy,
> upload tops out at about **50 Mbps**. Higher upload speeds (up to ~500 Mbps)
> **require changing the CoPP policy**. See the
> [upload notice](#notice-upload-test-and-copp).

> **Why not pull straight from GitHub?** The switch only accepts plain `http://`
> image URLs. GitHub release downloads are HTTPS-only with redirects, and the
> switch rejects them as `invalid URL`. The image must be hosted on a local HTTP
> server the switch can reach. The steps below are the fastest way to do that.

**1. Download the image and serve it over HTTP.** On any machine with Docker
that the switch can reach, without cloning or building:

```bash
mkdir speedtest-image && cd speedtest-image
curl -LO https://github.com/matantal1/aoscx-containers/releases/latest/download/speedtest.tar
docker run -d --name speedtest-image-server -p 8000:80 \
    -v "$PWD:/usr/share/nginx/html:ro" nginx:alpine
```

Without Docker, run `python3 -m http.server 8000` in the same folder instead.
Check the server with `curl -I http://<HOST-IP>:8000/speedtest.tar` and expect
`200 OK`.

For a permanent image server with directory listing and no-cache headers, use
the [HPEN image server](../HPEN-image-server/README.md) from a clone of this
repository instead.

**2. Configure the switch:**

```
switch(config)# container speedtest
switch(config-container-speedtest)# image-location http://<HOST-IP>:8000/speedtest.tar vrf default allow-unsigned
switch(config-container-speedtest)# restrict cpu 20
switch(config-container-speedtest)# restrict memory 512
switch(config-container-speedtest)# network vrf default
switch(config-container-network-vrf-default)# port-map host-port 8181 container-port 8181 protocol tcp
switch(config-container-network-vrf-default)# exit
switch(config-container-speedtest)# enable
switch(config-container-speedtest)# end
switch# show container speedtest          ! wait for: Container status : operational
```

Answer `y` to the `allow-unsigned` prompt.

**3. Run a test:** open `http://<SWITCH-IP>:8181/` and click **Start**.

When you're done, disable it with `no enable`. If the container doesn't
come up, see [DEPLOY.md → Troubleshooting](DEPLOY.md#troubleshooting).

---

## What is LibreSpeed?

[LibreSpeed](https://github.com/librespeed/speedtest) is an open-source,
self-hosted speed test with no Flash or Java, and no third-party servers. The
browser does all the measuring with JavaScript (`speedtest.js` and a Web Worker),
so the server only needs four simple HTTP endpoints:

| Test | Browser does | Server endpoint does |
|------|--------------|----------------------|
| **Ping / jitter** | Times many small HTTP requests | `/backend/empty.php`: returns `200` immediately |
| **Download** | Downloads data on several parallel streams for a fixed time | `/backend/garbage.php`: streams random bytes |
| **Upload** | POSTs data blobs (20 MB each, 3 parallel streams by default) for a fixed time | `/backend/empty.php`: reads the request body and discards it |
| **Client IP** | Shows the client's IP | `/backend/getIP.php` |

Results are computed in the browser. With `database_type="none"` the server
stores nothing.

### Why the Go backend

LibreSpeed has a PHP backend (normally run with nginx and PHP-FPM) and a Go
backend. This image uses the **Go backend** (`speedtest-go`), which suits a
switch better:

| | PHP + nginx | **Go (this image)** |
|---|---|---|
| Upload handling | Buffered to a temp file on disk | Read in memory and discarded |
| Disk I/O during a test | Yes (flash writes) | **None** |
| Processes | nginx + php-fpm + supervisor | **1** static binary |
| Image size | ~60 MiB | **~11 MiB** |
| Memory | Higher | ~10–35 MiB |
| Configuration | nginx, PHP and FPM tuning | One `settings.toml` |

The Go binary embeds the LibreSpeed web UI and keeps the standard `*.php`
URLs, so the normal front-end works unchanged.

---

## What's in the image

```
/aruba/manifest.yml     # required by the AOS-CX container manager (exec: /aruba/start.sh)
/aruba/start.sh         # exec /app/speedtest -c /app/settings.toml
/app/speedtest          # static Go binary (aarch64) with the embedded web UI
/app/settings.toml      # runtime configuration
/bin/sh                 # from alpine:3.20, needed by start.sh
```

The [Dockerfile](Dockerfile) cross-compiles Go natively, so no QEMU is needed to
build. It creates the Aruba files in the build stage and squashes the result
into one layer. [build.sh](build.sh) exports an uncompressed `docker save`-format
tar and **checks it against the switch's image requirements** before serving it.

### Configuration: [settings.toml](settings.toml)

| Setting | Value | Why |
|---------|-------|-----|
| `listen_port` | `8181` | Container port; must match `port-map ... container-port` |
| `database_type` | `"none"` | No telemetry or result storage, so no disk writes |
| `assets_path` | `""` | Use the web UI embedded in the binary |
| `server_lat` / `server_lng` | `1` / `1` | Must be non-zero. With `0/0` the server queries `ipinfo.io` at start-up with no timeout and can **hang** on networks without internet access |
| `redact_ip_addresses` | `true` | Don't expose client IPs in results |

You can override any key on the switch with `SPEEDTEST_<KEY>`, for example
`env SPEEDTEST_LISTEN_PORT value 8181`.

---

## Switch configuration (recommended)

```
container speedtest
    image-location http://<HTTP-SERVER-IP>:8000/speedtest.tar vrf default allow-unsigned
    restrict cpu 20
    restrict memory 512
    network vrf default
        port-map host-port 8181 container-port 8181 protocol tcp
        exit
    enable
```

Then check it and open the UI:

```
switch# show container speedtest      ! Container status: operational
                                      ! Image status    : allowed without signature
```

`http://<SWITCH-IP>:8181/` opens the classic UI, titled **LibreSpeed on CX**. Add `?design=new` for the modern UI.

### Why these values

| Line | Recommendation | Reason |
|------|----------------|--------|
| `restrict cpu 20` | **20%**, the maximum the CX 6300 accepts | The switch log showed `maxCPU: 20`, so higher values are rejected. The `speedtest` process itself uses only ~10% under load |
| `restrict memory 512` | **512 MB** | Measured use is ~10–35 MiB. 512 MB leaves plenty of headroom for parallel test streams. The 6300 allowed up to 1638 MB |
| `vrf default` (image) | VRF in which the HTTP server is reachable | Use `vrf mgmt` only if the image server is reached through the OOB management port |
| `network vrf default` | VRF in which clients reach the UI | The port-map exposes 8181 on the switch IPs in this VRF |
| `allow-unsigned` | Required | Self-built images aren't HPE-signed. Not available in enhanced secure mode |
| `.tar` URL | Uncompressed tar | The format the container manager loads |

---

## Notice: upload test and CoPP

> **Use this container mainly for download speed checks.** The upload test works,
> but by default it is **capped at about 50 Mbps**. Higher upload results need a
> **CoPP policy change** on the switch.

**Why:** the speed test runs on the switch itself, so uploads are addressed to
the switch's own IP and the hardware sends every packet to the switch CPU. The
CoPP `default` class rate-limits that traffic (factory value: `4225 pps`,
`burst 528`, about 50 Mbps) and drops the rest. Downloads are not affected
because traffic *leaving* the switch is not policed.

| CoPP `default` class | Upload result |
|---|---|
| Factory (`rate 4225 burst 528`) | ~50 Mbps |
| Raised (`rate 45000 burst 8000`) | ~500 Mbps, the practical maximum: one CPU core becomes saturated by packet processing |

**Changing the policy (only for an upload test):**

```
switch(config)# copp-policy default
switch(config-copp)# default-class priority 2 rate 45000 burst 8000   ! before the upload test
  ... run the upload test ...
switch(config-copp)# default-class priority 2 rate 4225 burst 528     ! restore factory values afterwards
```

- The `default` class covers **all** unclassified traffic sent to the CPU.
  Raising it weakens the switch's CPU protection, so revert it after testing.
- Values above `45000` add no speed. `burst` accepts `1-9999`.
- Watch the drops with `show copp-policy statistics non-zero`.

---

## Caveats

1. **The switch is the test endpoint.** Results cover the path from the client to
   the switch hosting the container: client NIC, cabling, access port, and any
   links up to that switch. Paths beyond it, such as other sites, the WAN, or
   the internet, are not tested. To test the aggregation layer, run the
   container on the aggregation switch.
2. **Upload is capped by CoPP.** See the [notice above](#notice-upload-test-and-copp).
3. **The browser and client matter.** Results depend on the client's browser,
   CPU and NIC. Run the test from a wired host. Wi-Fi or a busy VM can be the
   bottleneck.
4. **HTTP only, no TLS.** The UI is served over plain HTTP. Don't expose it
   beyond trusted networks.
5. **Switch-side container issues are possible.** On rare occasions the switch
   can fail to load or deploy the container even though the image is valid.
   Rebooting the switch is the recommended fix. See
   [DEPLOY.md → Switch-side Docker problems](DEPLOY.md#switch-side-docker-problems).

## Recommendations

- **Use it on small sites without servers** to validate client-to-access or
  client-to-aggregation performance. Use download speed, latency/jitter and
  reachability as the main indicators.
- **Test from a wired client first** to set a baseline, then compare Wi-Fi or
  other clients against it.
- **If upload speed matters,** raise CoPP temporarily as described in the
  [notice](#notice-upload-test-and-copp). Where two hosts are available, `iperf3`
  between them is another option for upload/bidirectional testing.
- **Disable it when not in use:** run `no enable` in the container context. This
  frees switch CPU and memory and closes port 8181.

---

## Third-party software

The pre-built `speedtest.tar` contains third-party software, each under its own
license. This repository's own files are [MIT](../LICENSE).

| Component | License | Source |
|-----------|---------|--------|
| [LibreSpeed speedtest-go](https://github.com/librespeed/speedtest-go) `v1.1.6`, including the embedded LibreSpeed web UI | LGPL-3.0 | [github.com/librespeed/speedtest-go/tree/v1.1.6](https://github.com/librespeed/speedtest-go/tree/v1.1.6) |
| Go module dependencies of speedtest-go | Various permissive licenses (MIT, BSD, Apache-2.0, MPL-2.0); see upstream `go.mod` | [go.mod @ v1.1.6](https://github.com/librespeed/speedtest-go/blob/v1.1.6/go.mod) |
| Alpine Linux 3.20 base: BusyBox, musl, apk-tools, ca-certificates, OpenSSL libs, zlib | GPL-2.0 (BusyBox, apk-tools, alpine-baselayout), MIT, Apache-2.0, MPL-2.0, Zlib | [Alpine aports 3.20-stable](https://gitlab.alpinelinux.org/alpine/aports/-/tree/3.20-stable) |

The image is built unmodified from these sources by [Dockerfile](Dockerfile).
The Dockerfile and upstream sources above are the complete source for
rebuilding the image.

---

## Rebuilding

```bash
cd speedtest
./build.sh                                   # build, verify, serve on :8000
SPEEDTEST_GO_VERSION=v1.1.7 ./build.sh       # build another upstream release
```

To make the switch download a rebuilt image, remove the image location and add
it again:

```
switch(config-container-speedtest)# no image-location
switch(config-container-speedtest)# image-location http://<HTTP-SERVER-IP>:8000/speedtest.tar vrf default allow-unsigned
```
