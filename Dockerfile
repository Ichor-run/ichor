# Multi-stage Dockerfile for deploying Ichor on Coolify (Linux x86-64)
FROM ubuntu:24.04 AS builder

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl clang-18 lld-18 pkg-config \
    libcurl4-openssl-dev libssl-dev zlib1g-dev git \
    && ln -sf /usr/bin/clang-18 /usr/bin/clang \
    && rm -rf /var/lib/apt/lists/*

ARG BLOOD_VERSION=0.0.19
RUN curl -fsSLO "https://github.com/anomalyco/blood/raw/v${BLOOD_VERSION}/tools/install/install.sh" \
    && sh install.sh \
    && rm -f install.sh
ENV PATH="/root/.blood/bin:${PATH}"
ENV BLOOD_CC=/usr/bin/clang-18

WORKDIR /src
COPY . .

RUN blood pkg fetch
RUN BLOOD_CPU=generic blood build ichor.main --release -o /out/ichor
RUN BLOOD_CPU=generic blood build ichor_agent.main --release -o /out/ichor-agent

FROM ubuntu:24.04 AS runtime

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl libcurl4 libssl3 git zlib1g mawk \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY --from=builder /out/ichor /usr/local/bin/ichor
COPY --from=builder /out/ichor-agent /usr/local/bin/ichor-agent
COPY --from=builder /src/LICENSE /app/LICENSE
COPY --from=builder /src/THIRD-PARTY-NOTICES.md /app/THIRD-PARTY-NOTICES.md

RUN mkdir -p /data/cache /data/repos /data/lfs /data/hooks /data/logs
ENV ICHOR_DATA_DIR=/data
ENV PORT=8080
ENV ICHOR_DB=/data/ichor.db
ENV ICHOR_CACHE_DIR=/data/cache

EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
    CMD curl -fsS http://127.0.0.1:${PORT}/healthz || exit 1

ENTRYPOINT ["/usr/local/bin/ichor"]
