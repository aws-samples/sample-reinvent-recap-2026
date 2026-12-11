# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# AWS Emulator container image, built from the Dockerfile in the official docs
# (https://docs.aws.amazon.com/emulator/latest/userguide/getting-started-docker.html), plus a
# signature check. No prebuilt image is published, so start-emulator.sh builds this one for you.
#
# EMULATOR_ARCH is x86_64 on Intel/AMD and aarch64 on Apple silicon and other Arm machines.
# start-emulator.sh picks the right value automatically.
# checkov:skip=CKV_DOCKER_2: no HEALTHCHECK in the image; start-emulator.sh polls the health route from the host (wait-health.sh), which needs the CA file the Emulator writes to the host.
FROM public.ecr.aws/amazonlinux/amazonlinux:2023-minimal
ARG EMULATOR_ARCH=x86_64
# checkov:skip=CKV_DOCKER_4: COPY cannot fetch a URL. The package is verified (key fingerprint and rpm --checksig) before rpm -i below.
ADD https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/latest/aws-emulator-${EMULATOR_ARCH}.rpm /tmp/aws-emulator.rpm
# checkov:skip=CKV_DOCKER_4: COPY cannot fetch a URL. The key fingerprint is checked before the key is imported below.
ADD https://downloads.aws.com/keys/gpg/current.asc /tmp/aws-publishing.asc
# Verify before installing: the key must have the published AWS fingerprint, and the RPM must carry its signature.
RUN gpg --show-keys --with-fingerprint --with-colons /tmp/aws-publishing.asc | grep -q '^fpr:::::::::98BCF336A3BE53B734E967C52E5BF49BD940F624:' \
    && rpm --import /tmp/aws-publishing.asc \
    && rpm --checksig /tmp/aws-emulator.rpm | grep -q 'digests signatures OK' \
    && rpm -i /tmp/aws-emulator.rpm && rm /tmp/aws-emulator.rpm /tmp/aws-publishing.asc \
    && mkdir -p /home/emulator && chown 1000 /home/emulator
USER 1000
ENV HOME=/home/emulator EMULATOR_BIND_ADDRESS=0.0.0.0
ENTRYPOINT ["aws-emulator"]
