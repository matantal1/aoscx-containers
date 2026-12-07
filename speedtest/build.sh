#!/bin/bash
# =============================================================
# build.sh â€” Build the LibreSpeed (Go) Aruba CX container image
#
# Output: speedtest.tar â€” an UNCOMPRESSED docker-save format archive.
# This is the format the Aruba CX container manager loads
# (see "Aruba CX Image Requirements" in DEPLOY.md).
#
# Requirements on your build machine:
#   - Docker with buildx (the Go binary is cross-compiled natively,
#     so no QEMU emulation is needed to build)
#   - Python 3 (for the HTTP server and tar verification)
#   - Internet access (to clone https://github.com/librespeed/speedtest-go)
#
# Run from the speedtest/ directory.
# =============================================================

set -e

IMAGE_NAME="speedtest"
IMAGE_TAG="2.1.0"
SPEEDTEST_GO_VERSION="${SPEEDTEST_GO_VERSION:-v1.1.6}"
OUTPUT_FILE="${IMAGE_NAME}.tar"

echo "======================================================="
echo "  LibreSpeed (Go) â€” Aruba CX ARM64 Container Build"
echo "======================================================="

# ------ Step 1+2: Build ARM64 image and export it as a docker-save tar ------
# type=docker writes the same archive format as `docker save` (manifest.json +
# OCI index) straight from the build, so it contains only this image.
# oci-mediatypes=false: Docker v2 media types, matching images previously
# deployed successfully (not confirmed as required â€” the switch's Docker 25
# also accepts OCI).
# `docker save` from Docker Desktop's image store would also bundle provenance
# referrer manifests attached to the image; --provenance/--sbom=false stops
# buildx from adding attestation manifests.
echo ""
echo "[1/4] Building ARM64 image (speedtest-go ${SPEEDTEST_GO_VERSION})..."
rm -f "${OUTPUT_FILE}"
docker buildx build \
    --platform linux/arm64 \
    --build-arg "SPEEDTEST_GO_VERSION=${SPEEDTEST_GO_VERSION}" \
    --tag "${IMAGE_NAME}:${IMAGE_TAG}" \
    --provenance=false \
    --sbom=false \
    --output "type=docker,dest=${OUTPUT_FILE},oci-mediatypes=false" \
    .

echo ""
echo "[2/4] Exported ${OUTPUT_FILE} (uncompressed docker-save format)."

# ------ Step 3: Verify tar contents + size ------
echo ""
echo "[3/4] Verifying ${OUTPUT_FILE}..."
python3 - "${OUTPUT_FILE}" <<'PY'
import json, sys, tarfile
t = tarfile.open(sys.argv[1])
man = json.load(t.extractfile("manifest.json"))[0]
cfg = json.load(t.extractfile(man["Config"]))
errors = []
if cfg.get("architecture") != "arm64": errors.append(f"architecture is {cfg.get('architecture')}, expected arm64")
files = {}
for layer in man["Layers"]:
    for m in tarfile.open(fileobj=t.extractfile(layer)):
        files[m.name.lstrip("./")] = m
# Exactly one image (arm64) â€” no buildx attestation / provenance referrer manifests
idx = json.load(t.extractfile("index.json"))["manifests"]
if len(json.load(t.extractfile("manifest.json"))) != 1 or len(idx) != 1:
    errors.append(f"archive lists {len(idx)} manifests, expected 1 (attestation/referrer entries present)")
DOCKER_V2 = "application/vnd.docker.distribution.manifest.v2+json"
if idx and idx[0].get("mediaType") != DOCKER_V2:
    errors.append(f"manifest media type is {idx[0].get('mediaType')}, switch needs {DOCKER_V2} (build with oci-mediatypes=false)")
for f in ("aruba/manifest.yml", "aruba/start.sh", "bin/sh"):
    if f not in files: errors.append(f"/{f} missing")
if "aruba/manifest.yml" in files:
    mf = tarfile.open(fileobj=t.extractfile(man["Layers"][-1])).extractfile(files["aruba/manifest.yml"]).read().decode()
    exe = next((l.split(":", 1)[1].strip() for l in mf.splitlines() if l.strip().startswith("exec:")), "")
    if not exe: errors.append("manifest.yml has no 'exec:' entry")
    elif exe.lstrip("/") not in files: errors.append(f"manifest exec target {exe} not found in image")
if "aruba/start.sh" in files and not files["aruba/start.sh"].mode & 0o111:
    errors.append("/aruba/start.sh is not executable")
print(f"  arch={cfg.get('architecture')} layers={len(man['Layers'])} cmd={cfg['config'].get('Cmd')}")
if errors:
    print("  ERROR: " + "; ".join(errors)); sys.exit(1)
print("  OK â€” arm64, Docker v2 media types, /aruba/manifest.yml and executable /aruba/start.sh present.")
PY

SIZE_MB=$(du -m "${OUTPUT_FILE}" | cut -f1)
echo "  Image size: ${SIZE_MB} MiB  (Aruba CX 6300/6400 limit: 500 MiB)"
if [ "${SIZE_MB}" -gt 500 ]; then
    echo "  WARNING: Image exceeds the 500 MiB switch limit!"
fi

# ------ Step 4: Serve via HTTP ------
echo ""
echo "[4/4] Starting HTTP server..."
echo ""
echo "  Switch config command:"
echo "    image-location http://<YOUR-BUILD-SERVER-IP>:8000/${OUTPUT_FILE} vrf default allow-unsigned"
echo ""
echo "  After deploying, the speedtest UI will be available at:"
echo "    http://<SWITCH-IP>:8181/"
echo ""
echo "  Press Ctrl+C to stop the HTTP server when the switch has downloaded the image."
echo ""
python3 -m http.server 8000