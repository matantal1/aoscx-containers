# AOS-CX Containers

Container images for **HPE Aruba Networking CX switches** (AOS-CX 10.16+), built
for the switch's built-in container infrastructure. They were developed and
tested on an **Aruba CX 6300 running the AOS-CX 10.16 branch**. That switch has
an ARM64 CPU and a 500 MiB image limit.

## Projects

| Project | Description | Docs |
|---------|-------------|------|
| **[speedtest](speedtest/)** | Browser speed test hosted **on the access or aggregation switch**, so you can test client network performance at small sites with no server for speed tests. Based on [LibreSpeed](https://github.com/librespeed/speedtest) (Go backend), ~11 MiB image, port 8181 | [README](speedtest/README.md): [TL;DR](speedtest/README.md#tldr), overview, switch config, caveats · [DEPLOY](speedtest/DEPLOY.md): build, deploy, troubleshooting |
| **[HPEN-image-server](HPEN-image-server/)** | nginx container that serves images to switches over HTTP. Runs on your build machine | [README](HPEN-image-server/README.md) |

Pre-built images are on the
[Releases](https://github.com/matantal1/aoscx-containers/releases) page.

## Quick start

The switch only accepts plain `http://` image URLs, so it **can't pull directly
from GitHub**, which is HTTPS-only. Host the image on any machine the switch can
reach:

1. **Download and serve the image.** No clone or build is needed:

   ```bash
   mkdir speedtest-image && cd speedtest-image
   curl -LO https://github.com/matantal1/aoscx-containers/releases/latest/download/speedtest.tar
   docker run -d --name speedtest-image-server -p 8000:80 \
       -v "$PWD:/usr/share/nginx/html:ro" nginx:alpine     # or: python3 -m http.server 8000
   ```

   For a permanent server, use the [HPEN image server](HPEN-image-server/README.md),
   or build the image yourself with `cd speedtest && ./build.sh`.
2. **Configure the switch** with the
   [recommended config](speedtest/README.md#switch-configuration-recommended):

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

3. **Browse to** `http://<SWITCH-IP>:8181/`.

> **Speedtest is mainly for download speed checks** from clients to the switch.
> Upload is capped at about **50 Mbps** by the switch's default CoPP policy and
> needs a [CoPP change](speedtest/README.md#notice-upload-test-and-copp) to go
> higher. See the [caveats](speedtest/README.md#caveats).

## Repository layout

```
.
├── README.md                 # this file
├── LICENSE                   # MIT (this repository's own files)
├── CLAUDE.md                 # build conventions + AOS-CX image requirements (for contributors/AI agents)
├── speedtest/
│   ├── README.md             # what it is, switch config, caveats, recommendations
│   ├── DEPLOY.md             # step-by-step deployment + troubleshooting
│   ├── Dockerfile
│   ├── build.sh              # build + verify + serve
│   └── settings.toml
└── HPEN-image-server/
    ├── README.md
    ├── Dockerfile
    └── nginx.conf
```

## Building your own AOS-CX container

The switch only loads images that meet specific requirements:

- `linux/arm64`, ≤ 500 MiB (6300/6400/8360)
- an uncompressed `docker save`-format `.tar` containing exactly one image
- `/aruba/manifest.yml`, whose `exec` points to an executable `/aruba/start.sh`
- `allow-unsigned` on `image-location`

[CLAUDE.md](CLAUDE.md) and
[speedtest/DEPLOY.md](speedtest/DEPLOY.md#aruba-cx-image-requirements) cover
these in detail. [speedtest/build.sh](speedtest/build.sh) includes a
verification step that you can reuse.

## Reference

- HPE [*AOS-CX 10.16 Containers Guide*](https://arubanetworking.hpe.com/techdocs/AOS-CX/10.16/PDF/containers.pdf)
- [LibreSpeed](https://github.com/librespeed/speedtest) and
  [speedtest-go](https://github.com/librespeed/speedtest-go)

## License

This repository's own files (Dockerfiles, scripts, configuration and
documentation) are licensed under the [MIT License](LICENSE).

The pre-built `speedtest.tar` image on the Releases page also contains
third-party software under its own licenses, including **LGPL-3.0**
(LibreSpeed speedtest-go) and **GPL-2.0** (BusyBox and other Alpine Linux
packages). See [speedtest/README.md → Third-party software](speedtest/README.md#third-party-software).

Not affiliated with or endorsed by Hewlett Packard Enterprise. HPE, Aruba and
AOS-CX are trademarks of Hewlett Packard Enterprise Development LP.
