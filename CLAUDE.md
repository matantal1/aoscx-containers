# Building containers for AOS-CX

Conventions and requirements for building container images that run on HPE
Aruba Networking CX switches (AOS-CX 10.16 or later). `speedtest/` is the
reference implementation. This file is also used as context by AI coding assistants.

---

## Hardware Constraints

| Switch | CPU Arch | Max Image Size |
|--------|----------|----------------|
| CX 6300F/M | ARM64 | 500 MiB |
| CX 6400    | ARM64 | 500 MiB |

- Images **must** be built for `linux/arm64`. An `amd64` image will not load.
- Target image size well under 500 MiB (the speedtest reference is ~11 MiB).
- AOS-CX 10.16+ is required for container support.

---

## Image Requirements (what the switch loads)

Source: HPE's [*AOS-CX 10.16 Containers Guide*](https://arubanetworking.hpe.com/techdocs/AOS-CX/10.16/PDF/containers.pdf). The details below
were confirmed by deploying `speedtest/` on a CX 6300.

1. **Archive:** an **uncompressed `docker save`-format `.tar`**
   (`manifest.json` + `index.json` + `oci-layout` + `blobs/`), served as the
   `.tar` itself. This is the format confirmed on the switch. HPE's CLI examples name the file
   `container.img`, but that is only an example URL. Do not gzip the archive.
2. **Transport:** plain **HTTP** only. HTTPS is not supported by the container framework.
3. **Architecture / size:** `arm` (`linux/arm64`) ≤ 500 MiB on 6300/6400/8360;
   `x86_64` ≤ 1000 MiB on 8320/8325/9300/10000.
4. **`/aruba/manifest.yml`** must exist. Its `metadata.exec` must point to a file
   in the image. Otherwise: `Manifest status reason: 'exec' file not found in container`.
5. **`/aruba/start.sh`** must be executable, run the service in the foreground
   (`exec ...`), and not need an interactive TTY. The image must contain the shell
   named in its shebang.
6. **Unsigned images** need `allow-unsigned` on `image-location`.
7. **One image per archive.** Build with `--provenance=false --sbom=false` so buildx
   adds no attestation manifests. On Docker Desktop, prefer
   `buildx --output type=docker,dest=...` over `docker save`, because `docker save`
   also bundles provenance referrers attached in the local image store.
8. **Media types:** export with `oci-mediatypes=false` (Docker v2 media types) to
   match previously deployed images. This is not confirmed as required, because
   the switch runs Docker 25.0.2, which accepts OCI too.

### Switch-side failures (`unpack failed` / `network isolation`)

If the image downloads but acquire fails (`Image status: unpack failed`, empty
`Response from image load`, `image name is not found`), or deploy fails with
`failed to configure network isolation`, the problem is on the switch, not in
the image. **Recommend rebooting the switch.** As a workaround for acquire
failures only, the switch's Docker service can be restarted in `start-shell`
(`sudo systemctl restart docker`) when no other containers are running.
Changes to the underlying OS are at the user's own responsibility, so don't
document or suggest other shell commands. See `speedtest/DEPLOY.md` →
*Switch-side Docker problems*.

Manifest schema:

```yaml
manifest_version: '1'
metadata:
  version: '1.0.0'        # shown as "Image version" in show container
  name: <app_name>
  description: <text>
  exec: /aruba/start.sh   # endpoint the container manager executes
```

`speedtest/build.sh` contains a verification step that checks all of the above
on the built tar. Reuse it for new projects.

---

## Standard Dockerfile Pattern

Every container image needs two Aruba-specific files injected at build time:

```
/aruba/manifest.yml   — metadata required by the switch container manager
/aruba/start.sh       — entry point called by the switch to start the app
```

Minimal Dockerfile skeleton:

```dockerfile
FROM python:3.11-alpine
# ... install deps, copy app code ...

# Aruba AOS-CX manifest (required)
RUN mkdir -p /aruba && \
    printf '#!/bin/sh\nexec <YOUR_START_COMMAND>\n' > /aruba/start.sh && \
    chmod +x /aruba/start.sh && \
    printf "manifest_version: '1'\nmetadata:\n  version: '1.0.0'\n  name: <APP_NAME>\n  description: <DESCRIPTION>\n  exec: /aruba/start.sh\n" > /aruba/manifest.yml

CMD ["/aruba/start.sh"]
```

Keep images small: use Alpine-based base images, remove build tools after pip
install (`apk del gcc musl-dev ...`), and avoid bundling unused assets.

---

## Standard Build Script Pattern

Cross-compilation on a Linux/Mac x86 or ARM build machine requires QEMU:

```bash
#!/bin/bash
set -e

IMAGE_NAME="my-app"
IMAGE_TAG="1.0.0"
OUTPUT_FILE="${IMAGE_NAME}.tar"

# 1. Enable ARM64 cross-compilation
docker run --rm --privileged multiarch/qemu-user-static --reset -p yes
docker buildx create --name aruba-builder --use 2>/dev/null || docker buildx use aruba-builder

# 2. Build and export as an uncompressed docker-save format tar
#    (no attestation manifests — see "Image Requirements")
docker buildx build \
    --platform linux/arm64 \
    --tag "${IMAGE_NAME}:${IMAGE_TAG}" \
    --provenance=false \
    --sbom=false \
    --output "type=docker,dest=${OUTPUT_FILE},oci-mediatypes=false" \
    .

# 3. Verify size
SIZE_MB=$(du -m "${OUTPUT_FILE}" | cut -f1)
echo "Image size: ${SIZE_MB} MiB (limit: 500 MiB)"

# 4. Serve via HTTP (switch pulls from here)
python3 -m http.server 8000
```

The HTTP server must stay running while the switch downloads the image.
The build machine must be reachable from the switch in the VRF used by `image-location`.

---

## Switch Configuration (AOS-CX CLI)

```
switch# config

# Create container context (letters, numbers, underscores only; max 64 chars)
switch(config)# container <app_name>

# Set image source (replace with your build server IP)
switch(config-container-<app_name>)# image-location http://<BUILD-SERVER-IP>:8000/<app>.tar vrf default allow-unsigned

# Set environment variables (optional)
switch(config-container-<app_name>)# env <VAR_NAME> value <value>

# Attach the container to a VRF and expose a port (host_port on the switch -> container_port)
switch(config-container-<app_name>)# network vrf default
switch(config-container-network-vrf-default)# port-map host-port <host_port> container-port <container_port> protocol tcp
switch(config-container-network-vrf-default)# exit

# Start the container
switch(config-container-<app_name>)# enable

# Verify
switch# show container <app_name>
switch# show container <app_name> logs
```

---

## Reference Project

`speedtest/` is a complete, working example, deployed and tested on a CX 6300
running the AOS-CX 10.16 branch.
Use it as a reference for:

- `Dockerfile`: native cross-compile for ARM64, Aruba manifest injection, and a
  squash to a single layer
- `build.sh`: buildx export to a docker-save tar, plus verification of all image requirements
- `settings.toml`: runtime config, overridable via `env` on the switch
- `DEPLOY.md`: full deployment guide, switch-side troubleshooting, and performance limits

`HPEN-image-server/` serves built images to switches over HTTP from the build machine.

---

## Common Pitfalls

- **Wrong architecture**: Never use `docker build` alone — always use `docker buildx --platform linux/arm64`.
- **Missing /aruba files**: The switch will refuse to start a container without `/aruba/manifest.yml` and `/aruba/start.sh`.
- **Compressed / wrong archive**: Serve the uncompressed `docker save`-format `.tar`; do not gzip it.
- **Attestation manifests**: Build with `--provenance=false --sbom=false` so the archive holds exactly one image.
- **Container name**: Only `[a-zA-Z0-9_]`, max 64 characters. No hyphens.
- **VRF**: Specify the VRF through which the image server is reachable (`vrf default` in the examples; use `vrf mgmt` only if the server is reached via the OOB management port). The container `network vrf` sets where its ports are exposed.
- **allow-unsigned**: Required for self-built images not signed by HPE.
- **HTTP server must stay up**: The switch streams the image over HTTP — stopping the server mid-download fails the pull.
