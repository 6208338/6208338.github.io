FROM debian:bookworm-slim
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends tgt libiscsi-bin iproute2 iputils-ping netcat-openbsd procps && rm -rf /var/lib/apt/lists/*
