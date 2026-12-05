# HPEN Image Server

A small nginx container that serves built container images (`.tar`) over
**plain HTTP**, so HPE Aruba Networking CX switches can pull them with
`image-location`. AOS-CX supports HTTP only, not HTTPS, for container images.

It runs on your **build machine or any Docker host** (amd64 or arm64), **not**
on the switch.

| | |
|---|---|
| Base image | `nginx:alpine` |
| Port | `8000/tcp` |
| Content | Mounted read-only at `/srv/images`. Images are not baked in |
| Features | Directory listing, `no-cache` headers (switches always get the latest file), `sendfile` for large files, access log to `docker logs` |

## Usage

From the repository root, serving the `speedtest/` folder:

```bash
docker build -t hpen-image-server HPEN-image-server
docker run -d --name hpen-image-server --restart unless-stopped \
    -p 8000:8000 -v "$PWD/speedtest:/srv/images:ro" hpen-image-server
```

On Windows (PowerShell), use an absolute path for the volume, for example
`-v "C:\path\to\aoscx-containers\speedtest:/srv/images:ro"`.

Check it, then point the switch at it:

```bash
curl -I http://<HOST-IP>:8000/speedtest.tar     # 200 OK + Content-Length
```

```
switch(config-container-speedtest)# image-location http://<HOST-IP>:8000/speedtest.tar vrf default allow-unsigned
```

Because the folder is mounted, a rebuilt `speedtest.tar` is served right away.
On the switch, remove the image location and add it again so it downloads the
new file.

## Notes

- The host must be reachable from the switch in the VRF used by
  `image-location`. Test with `ping <HOST-IP> vrf default` on the switch.
- On Windows, allow inbound TCP 8000 in the firewall for Docker Desktop.
- Stop it when it's no longer needed: `docker rm -f hpen-image-server`.
