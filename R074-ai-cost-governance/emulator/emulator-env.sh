#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Point your shell at a running Emulator. Source it; do not execute it:
#
#   source emulator/emulator-env.sh [PORT]
#
# Sets the variables from "Pointing your AWS SDK at AWS Emulator" in the user guide and unsets
# anything that could supply real AWS credentials, so a mistake cannot reach your real account.

_emu_port="${1:-${EMULATOR_PORT:-9297}}"
_emu_dir="$HOME/.aws/emulator/${_emu_port}"

export AWS_ENDPOINT_URL="https://127.0.0.1:${_emu_port}"
export AWS_SHARED_CREDENTIALS_FILE="${_emu_dir}/emulator_credentials"
export AWS_CONFIG_FILE="${_emu_dir}/config"
export AWS_CA_BUNDLE="${_emu_dir}/ca.pem"
export NODE_EXTRA_CA_CERTS="${_emu_dir}/ca.pem"   # AWS SDK for JavaScript v3 (Node.js) needs this
export AWS_EC2_METADATA_DISABLED=true
export AWS_DISABLE_HOST_PREFIX_INJECTION=true
export AWS_REGION=us-east-1
export AWS_DEFAULT_REGION=us-east-1
export AWS_MAX_ATTEMPTS="${AWS_MAX_ATTEMPTS:-2}"
export EMULATOR_TELEMETRY="${EMULATOR_TELEMETRY:-off}"
export EMULATOR_ACTIVE_PORT="${_emu_port}"
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE
# A service-specific endpoint (AWS_ENDPOINT_URL_SNS and friends) wins over AWS_ENDPOINT_URL, so drop them all.
for _emu_v in $(compgen -e | grep '^AWS_ENDPOINT_URL_' || true); do unset "$_emu_v"; done
unset _emu_v

if [[ ! -f "${_emu_dir}/emulator_credentials" ]]; then
  printf 'NOTE: no Emulator files found in %s. Start one first: emulator/start-emulator.sh %s\n' "${_emu_dir}" "${_emu_port}" >&2
fi
unset _emu_port _emu_dir
