#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Delete everything the demo created (tag demo=R106 AND a Name starting with the prefix), then sweep.
#   ./teardown.sh [--all] [--yes]   delete everything (the default), then sweep. One report line per resource.
#                                   Asks first unless --yes or --all is given (both: no prompts, for scripted cleanup).
#   ./teardown.sh --check           read-only: one report line per resource, no write or delete call.
# Exit 0 only when the sweep finds nothing left (--all always exits 0 and reports LEFT lines). Safe to run again.
set -euo pipefail

# Parse before anything else runs: an unknown flag must stop here, before any AWS call.
CHECK=0; ALL=0; YES=0
for a in "$@"; do
  case "$a" in
    --check) CHECK=1 ;;
    --all) ALL=1 ;;
    --yes) YES=1 ;;
    -h|--help) sed -n '/^# Delete everything/,/^set -/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$a'. Use --check (read-only) or --all." >&2; exit 2 ;;
  esac
done
if [[ "$CHECK" == 1 && "$ALL" == 1 ]]; then echo "Choose --check or --all, not both." >&2; exit 2; fi

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
td_init "$HERE"
aws_env

# ---- inventory: read-only calls only (describe-*, get-*); results are reported through the td_* lines -------
# Tag AND Name prefix, so another prefix's run (or anything that copied the tag) is left alone.
TAG="Name=tag:demo,Values=R106"
OWNED=("$TAG" "Name=tag:Name,Values=$PREFIX-*")
KINDS="instance snapshot volume endpoint security-group iam-role instance-profile"

# inv KIND CMD... -> "KIND<TAB>ID" per resource, or "UNCHECKED<TAB>KIND" when the read call fails.
inv() {
  local kind="$1" out id; shift
  if ! out="$("$@" 2>/dev/null </dev/null)"; then printf 'UNCHECKED\t%s\n' "$kind"; return 0; fi
  for id in $out; do [[ "$id" == None ]] || printf '%s\t%s\n' "$kind" "$id"; done
}
# inv_iam KIND CMD... -> same, but "NoSuchEntity" means the resource is not there (not a failed check).
inv_iam() {
  local kind="$1" out; shift
  if out="$("$@" 2>&1 </dev/null)"; then printf '%s\t%s\n' "$kind" "$out"
  elif [[ "$out" != *NoSuchEntity* ]]; then printf 'UNCHECKED\t%s\n' "$kind"; fi
}
inventory() {
  inv instance aws ec2 describe-instances --filters "${OWNED[@]}" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
    --query 'Reservations[].Instances[].InstanceId' --output text
  inv snapshot aws ec2 describe-snapshots --owner-ids self --filters "${OWNED[@]}" --query 'Snapshots[].SnapshotId' --output text
  inv volume aws ec2 describe-volumes --filters "${OWNED[@]}" \
    --query "Volumes[?State!='deleting'&&State!='deleted'].VolumeId" --output text
  inv endpoint aws ec2 describe-vpc-endpoints --filters "${OWNED[@]}" \
    --query "VpcEndpoints[?contains(['deleted','Deleted','deleting','Deleting'],State)==\`false\`].VpcEndpointId" --output text
  inv security-group aws ec2 describe-security-groups --filters "Name=group-name,Values=$PREFIX-sg" "$TAG" \
    --query 'SecurityGroups[].GroupId' --output text
  inv_iam iam-role aws iam get-role --role-name "$PREFIX-ssm-role" --query Role.RoleName --output text
  inv_iam instance-profile aws iam get-instance-profile --instance-profile-name "$PREFIX-ssm-profile" \
    --query InstanceProfile.InstanceProfileName --output text
}

none_label() {
  case "$1" in
    instance) echo "EC2 instances tagged demo=R106 named $PREFIX-* in $REGION" ;;
    snapshot) echo "EBS snapshots tagged demo=R106 named $PREFIX-* in $REGION" ;;
    volume) echo "EBS volumes tagged demo=R106 named $PREFIX-* in $REGION" ;;
    endpoint) echo "VPC endpoints tagged demo=R106 named $PREFIX-* in $REGION" ;;
    security-group) echo "security group $PREFIX-sg tagged demo=R106 in $REGION" ;;
    iam-role) echo "IAM role $PREFIX-ssm-role" ;;
    instance-profile) echo "IAM instance profile $PREFIX-ssm-profile" ;;
  esac
}
one_label() {
  case "$1" in
    instance) echo "EC2 instance $2 ($REGION)" ;;
    snapshot) echo "EBS snapshot $2 ($REGION)" ;;
    volume) echo "EBS volume $2 ($REGION)" ;;
    endpoint) echo "VPC endpoint $2 ($REGION)" ;;
    security-group) echo "security group $2 ($PREFIX-sg, $REGION)" ;;
    iam-role) echo "IAM role $2" ;;
    instance-profile) echo "IAM instance profile $2" ;;
  esac
}

LEFT_N=0
left() { LEFT_N=$((LEFT_N + 1)); td_left "$@"; }
has() { grep -Fxq -- "$2" <<<"$1"; }                       # has LINES LINE
ids_of() { awk -F'\t' -v k="$1" '$1 == k { print $2 }' <<<"$2"; }   # ids_of KIND LINES

# report MODE BEFORE AFTER: check -> FOUND/NONE from BEFORE. all -> REMOVED/LEFT/NONE from BEFORE vs AFTER.
report() {
  local mode="$1" before="$2" after="$3" final="$3" kind id seen
  if [[ "$mode" == check ]]; then final="$before"; fi
  for kind in $KINDS; do
    seen=0
    for id in $(ids_of "$kind" "$before"); do
      seen=1
      if [[ "$mode" == check ]]; then td_found "$(one_label "$kind" "$id")"
      elif has "$after" "$kind"$'\t'"$id"; then left "$(one_label "$kind" "$id")" "$(td_cmd --all --yes)"
      else td_removed "$(one_label "$kind" "$id")"; fi
    done
    if [[ "$mode" == all ]]; then
      for id in $(ids_of "$kind" "$after"); do
        if has "$before" "$kind"$'\t'"$id"; then continue; fi
        seen=1; left "$(one_label "$kind" "$id")" "$(td_cmd --all --yes)"
      done
    fi
    if has "$final" $'UNCHECKED\t'"$kind"; then
      seen=1
      left "could not check $(none_label "$kind") (the AWS call failed)" "Sign in (for example: aws login), then: $(td_cmd --check)"
    fi
    if [[ "$seen" == 0 ]]; then td_none "$(none_label "$kind")"; fi
  done
}
# ---- end inventory --------------------------------------------------------------------------------------------

if [[ "$CHECK" == 1 ]]; then
  info "Checking R106 in $REGION (read-only: no write or delete call)"
  report check "$(inventory)" ""
  exit 0
fi

info "Tearing down R106 in $REGION as $(whoami_aws)"
BEFORE="$(inventory)"
if [[ "$YES" == 0 && "$ALL" == 0 ]]; then
  N="$(awk -F'\t' 'NF && $1 != "UNCHECKED"' <<<"$BEFORE" | wc -l | tr -d ' ')"
  log "    Found $N resource(s): tagged demo=R106 and named $PREFIX-*, plus IAM $PREFIX-ssm-role / -profile."
  read -r -p "Delete them? [y/N] " ans || ans=""
  [[ "$ans" == "y" || "$ans" == "Y" ]] || die "Stopped, nothing deleted."
fi
RC=0; r106 teardown || RC=$?
report all "$BEFORE" "$(inventory)"
# The Python sweep also looks for untagged same-name groups, network interfaces and key pairs.
if [[ "$RC" != 0 && "$LEFT_N" == 0 ]]; then
  left "R106 teardown or its sweep stopped with exit $RC (see the lines above)" "Run it again: $(td_cmd --all --yes)"
fi
if [[ "$LEFT_N" == 0 ]]; then ok "Nothing tagged demo=R106 or named $PREFIX-* is left in $REGION"; fi
[[ "$ALL" == 1 || "$LEFT_N" == 0 ]] || exit 1
