#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Runs ON the instance (sent by SSM Run Command, next to stream.c in the same directory).
# Installs gcc, compiles stream.c, runs it 3 times and prints every run; the demo takes
# the median per kernel. Output: "INFO <key> <value>" lines, then "<Kernel> <MB/s>" lines.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
N="${STREAM_ELEMENTS:-100000000}"

if ! command -v gcc >/dev/null 2>&1; then
  # Reaches the Amazon Linux 2023 repository bucket through the S3 gateway endpoint.
  # dnf output goes to stderr so a failed install shows in the Run Command error, not the parse.
  dnf install -y -q gcc >&2 || { echo "ERROR dnf install gcc failed" >&2; exit 1; }
fi
gcc -O3 -o stream stream.c

echo "INFO arch $(uname -m)"
echo "INFO nproc $(nproc)"
echo "INFO cpu $(lscpu | sed -n 's/^Model name:[[:space:]]*//p' | head -n 1)"
echo "INFO gcc $(gcc -dumpfullversion)"
echo "INFO elements $N"
for run in 1 2 3; do
  echo "INFO run $run"
  ./stream "$N" 10 2>/dev/null
done
