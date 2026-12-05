# ============================================================
# HPEN Image Server
# Serves .tar container images over HTTP for HPE Aruba Networking CX switches
#
# Runs on the BUILD MACHINE (amd64) — NOT on the switch.
# Mount your images directory at /srv/images at runtime.
# ============================================================
FROM nginx:alpine

# Remove default site
RUN rm /etc/nginx/conf.d/default.conf

COPY nginx.conf /etc/nginx/conf.d/hpen-image-server.conf

# Images are mounted at runtime via -v, not baked in
VOLUME ["/srv/images"]

EXPOSE 8000

CMD ["nginx", "-g", "daemon off;"]
