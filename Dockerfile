# homebase-matter — Matter sidecar
# Designed for Linux hosts with --network=host --privileged
# (required for BLE commissioning and mDNS multicast)
FROM python:3.12.8-slim

COPY --from=ghcr.io/astral-sh/uv:0.8.5 /uv /usr/local/bin/uv

RUN apt-get update && apt-get install -y --no-install-recommends \
    bluez \
    avahi-daemon \
    libnss-mdns \
    dbus \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev --no-cache --python /usr/local/bin/python3

COPY . .

ENV STORAGE=/data/matter

VOLUME ["/data/matter"]

EXPOSE 9222

CMD [".venv/bin/python", "main.py", "--listen", ":9222", "--storage", "/data/matter"]
