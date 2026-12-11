# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Tool runner image for the demo: the bundle's S3-mount image plus python3 and matplotlib, so the
# agent's bash tool can analyse a CSV and draw a chart. setup.sh copies this next to the bundle's
# files (cma-tool-runner, LICENSE, NOTICE, THIRD-PARTY-NOTICES, workspace/, mountpoint/) and builds
# it for linux/arm64 (the only platform AgentCore Runtime runs).
# checkov:skip=CKV_DOCKER_2: AgentCore Runtime checks the container's health; the image adds no HEALTHCHECK
FROM --platform=linux/arm64 public.ecr.aws/docker/library/debian:bookworm-20261104-slim@sha256:734a72b3d6142a71993b4bc580ca01d8ca687f77a2c422d96a961d3376b179bc

RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 python3-matplotlib \
 && rm -rf /var/lib/apt/lists/*

COPY --from=public.ecr.aws/amazonlinux/amazonlinux:2023 /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem /etc/ssl/certs/ca-certificates.crt
COPY --chmod=755 cma-tool-runner /opt/cma/bin/cma-tool-runner
COPY LICENSE NOTICE THIRD-PARTY-NOTICES /opt/cma/
COPY --chmod=755 mountpoint/mount-s3 /usr/local/bin/mount-s3
COPY --chmod=644 mountpoint/libfuse.so.2 /usr/lib/aarch64-linux-gnu/libfuse.so.2
COPY mountpoint/licenses/ /usr/share/doc/cma-mountpoint/
COPY --chown=65534:65534 workspace/ /mnt/workspace/
COPY --chown=65534:65534 workspace/ /workspace/

ENV CMA_TOOL_RUNNER_BIND=0.0.0.0:8080 \
    HOME=/workspace \
    MPLBACKEND=Agg \
    MPLCONFIGDIR=/tmp/mpl
# Root, so the tool runner can mount the session's S3 folders; it then drops to 65534 for good.
USER 0:0
WORKDIR /workspace
EXPOSE 8080
ENTRYPOINT ["/opt/cma/bin/cma-tool-runner", "agentcore", "--tool-user=65534:65534"]
