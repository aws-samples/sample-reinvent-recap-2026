#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Point your shell at a running Emulator. Source it; do not execute it:
#
#   source _shared/emulator/emulator-env.sh [PORT]
#
# Sets the variables from "Pointing your AWS SDK at AWS Emulator" in the user guide and unsets the
# common environment variables that supply real AWS credentials (keys, profile, container and
# web-identity credentials). It does not change your ~/.aws files or other credential sources.

_emu_port="${1:-${EMULATOR_PORT:-9297}}"
if ! [[ "${_emu_port}" =~ ^[0-9]{1,5}$ ]] || (( 10#${_emu_port} < 1 || 10#${_emu_port} > 65535 )); then
  printf 'ERROR: port must be a number from 1 to 65535, got %s. Nothing was changed.\n' "'${_emu_port}'" >&2
  unset _emu_port
  # shellcheck disable=SC2317  # exit is reached only when the file is executed instead of sourced
  return 1 2>/dev/null || exit 1
fi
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
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN AWS_PROFILE AWS_DEFAULT_PROFILE \
  AWS_CONTAINER_CREDENTIALS_RELATIVE_URI AWS_CONTAINER_CREDENTIALS_FULL_URI \
  AWS_CONTAINER_AUTHORIZATION_TOKEN AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE \
  AWS_WEB_IDENTITY_TOKEN_FILE AWS_ROLE_ARN AWS_ROLE_SESSION_NAME

if [[ ! -f "${_emu_dir}/emulator_credentials" ]]; then
  printf 'NOTE: no Emulator files found in %s. Start one first: _shared/emulator/start-emulator.sh %s\n' "${_emu_dir}" "${_emu_port}" >&2
fi
unset _emu_port _emu_dir
