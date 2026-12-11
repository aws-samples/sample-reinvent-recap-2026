#!/usr/bin/env bash
# Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
# SPDX-License-Identifier: MIT-0
# Remove everything this demo creates. Safe to run more than once.
#   * the notes dev server and the local stack (backend container, its database volume, Mailpit, their network),
#     via `aws amplifygen3 local stop` and `local destroy --yes`, for every staged run folder
#   * the staged copies in the workdir (default ~/.cache/sample-reinvent-recap-2026/R069-work) and out/ here (not node_modules/ or dist/)
#   * this demo's Emulator, if ./run.sh --emulator left one running (only on the configured emulator_port)
# The scripts never create anything in AWS. If you ran the README's cloud deploy, --cloud removes it (AWS_PROFILE, AWS_REGION).
#   ./teardown.sh --check      read-only: report what exists, local and (when credentials answer) the cloud app; deletes nothing
#   ./teardown.sh --cloud      delete the app r069-notes (app delete), then its /aws/amplifygen3/r069-notes/* log groups
#   ./teardown.sh --cloud --delete-service-role   also delete the account-wide AmplifyGen3ServiceRole, only when
#                              no Amplify Gen 3 app is left in AWS_REGION or in R069_AMPLIFY_REGIONS (space-separated)
#   ./teardown.sh --all --yes  ./teardown.sh plus --cloud, plus removes leftover amplify_r069-* Docker objects that run.sh recorded as its own; no prompts
set -euo pipefail
# shellcheck source=scripts/env.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/scripts/env.sh"
CHECK=0; ALL=0; CLOUD=0; DEL_SR=0
for a in "$@"; do
  case "$a" in
    --check) CHECK=1 ;;
    --all) ALL=1 ;;
    --cloud) CLOUD=1 ;;
    --delete-service-role) DEL_SR=1 ;;
    --yes) ;;
    -h|--help) sed -n '4,14p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option '$a'. Try --help." >&2; exit 2 ;;
  esac
done
[[ "$CHECK" == "1" && "$ALL" == "1" ]] && { echo "Use either --check or --all, not both." >&2; exit 2; }
[[ "$CHECK" == "1" && "$DEL_SR" == "1" ]] && { echo "--check deletes nothing; drop --delete-service-role." >&2; exit 2; }
[[ "$DEL_SR" == "1" && "$CLOUD" == "0" && "$ALL" == "0" ]] && { echo "--delete-service-role needs --cloud or --all." >&2; exit 2; }
td_init "$HERE"

with_timeout() { local s="$1"; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }   # macOS has no `timeout`
docker_ready() { command -v docker >/dev/null 2>&1 && with_timeout 10 docker info >/dev/null 2>&1; }
r069_names() { # r069_names c|v|n -> containers, volumes or networks of the local stack
  case "$1" in
    c) with_timeout 15 docker ps -a --format '{{.Names}}' ;;
    v) with_timeout 15 docker volume ls --format '{{.Name}}' ;;
    n) with_timeout 15 docker network ls --format '{{.Name}}' ;;
  esac 2>/dev/null | grep -E '^amplify[_-]r069-' || true
}
# Ownership: $WORK_ROOT is this demo's only if stage_project wrote its `current` pointer there. A folder that merely
# has the right name (a custom `workdir`) is never stopped, destroyed or deleted.
workdir_is_ours() { [[ -f "$WORK_ROOT/current" ]]; }
staged_dirs() {
  local d
  workdir_is_ours || return 0
  for d in "$WORK_ROOT" "$WORK_ROOT"/run-*; do [[ -f "$d/amplify.jsonc" ]] && printf '%s\n' "$d"; done
  return 0
}
# owned_names KIND -> the names of KIND (c, v, n) that exist now and are listed in the ownership ledger
owned_names() {
  local n
  [[ -f "$OWNED_FILE" ]] || return 0
  for n in $(r069_names "$1"); do grep -qxF "$1 $n" "$OWNED_FILE" && printf '%s\n' "$n"; done
  return 0
}
# dev_pids -> PIDs listening on the notes port (3000 and any frontend_port a staged run recorded) that run from the staged folders
dev_pids() {
  local ports="3000" d p pid cwd
  workdir_is_ours || return 0
  for d in $(staged_dirs); do p="$(jq -r '.local.frontend_port // empty' "$d/amplify.local.json" 2>/dev/null || true)"; [[ -n "$p" ]] && ports="$ports $p"; done
  for p in $ports; do
    for pid in $(lsof -nP -iTCP:"$p" -sTCP:LISTEN -t 2>/dev/null); do
      cwd="$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p' | head -n 1)"
      case "$cwd" in "$WORK_ROOT"|"$WORK_ROOT"/*) printf '%s\n' "$pid" ;; esac
    done
  done | sort -u
}
PORT="$(cfg_get emulator_port 9297)"
ENAME="aws-emulator-$PORT"
DOCKER_LEFT_DESC="could not check local Docker containers for R069 (Docker not running)"
DOCKER_LEFT_STEPS="Start Docker Desktop, then: $(td_cmd --all --yes)"

# report_group KIND_WORD IDS -> td line for a group of Docker objects
report_present() { # report_present WORD NAMES -> check: found/none
  if [[ -n "$2" ]]; then td_found "Docker $1 $(printf '%s' "$2" | tr '\n' ' ')"; else td_none "Docker $1 amplify_r069-*"; fi
}
# report_kind KIND WORD HAD RM -> after a teardown: one td line for KIND (c, v, n). RM is the docker subcommand that
# removes it. Sets DOCKER_LEFT=1 when an amplify_r069-* object of that kind is still there.
DOCKER_LEFT=0
report_kind() {
  local left; left="$(r069_names "$1" | tr '\n' ' ')"; left="${left% }"
  if [[ -n "$left" ]]; then
    DOCKER_LEFT=1
    if [[ -n "$(owned_names "$1")" ]]; then td_left "Docker $2 $left" "$(td_cmd --all --yes)   # run.sh recorded these as its own"
    else td_left "Docker $2 $left" "docker $4 $left   # check first that they are yours: teardown removes by name only what run.sh recorded"; fi
  elif [[ -n "$3" ]]; then td_removed "Docker $2 $(printf '%s' "$3" | tr '\n' ' ')"
  else td_none "Docker $2 amplify_r069-*"; fi
}

# ---------------------------------------------------------------- cloud (only what `aws amplifygen3 create` and `deploy` made)
APP="r069-notes"                                  # amplify.jsonc "name": every call below names exactly this app
LOG_PREFIX="/aws/amplifygen3/$APP/"               # the trailing slash keeps another app (r069-notes-2) out
ENV_ROLE_PREFIXES="Amplify-$APP-preview-role- Amplify-$APP-production-role-"   # the roles create made, then a suffix
SERVICE_ROLE="AmplifyGen3ServiceRole"             # account-wide: create makes it once, every Amplify Gen 3 app uses it
SERVICE_POLICY="arn:aws:iam::aws:policy/service-role/AmplifyGen3ServiceRolePolicy"
REGION="${AWS_REGION:-${AWS_DEFAULT_REGION:-}}"
CLOUD_CHECKED=0; CLOUD_LEFT=0
cloud_ready() {
  [[ -n "$REGION" ]] || REGION="$(aws configure get region 2>/dev/null || true)"
  [[ -n "$REGION" ]] && aws sts get-caller-identity --region "$REGION" >/dev/null 2>&1
}
words() { tr '\n' ' ' <<<"$1" | sed 's/ *$//'; }
# app_state -> present | absent | unknown
app_state() {
  local out rc
  out="$(aws amplifygen3 app get --app "$APP" --region "$REGION" 2>&1)" && rc=0 || rc=$?
  if grep -qF "App '$APP' not found" <<<"$out"; then echo absent
  elif [[ "$rc" == "0" ]] && grep -qE "(^|[^A-Za-z0-9_-])$APP([^A-Za-z0-9_-]|$)" <<<"$out"; then echo present
  else echo unknown; fi
}
# app_log_groups -> this app's log groups, one per line (ownership: name starts with $LOG_PREFIX); exit 1 if the list fails
app_log_groups() {
  local out g
  out="$(aws logs describe-log-groups --log-group-name-prefix "$LOG_PREFIX" --region "$REGION" \
    --query 'logGroups[].logGroupName' --output text 2>/dev/null)" || return 1
  for g in $out; do case "$g" in "$LOG_PREFIX"?*) printf '%s\n' "$g" ;; esac; done
}
# env_roles -> environment roles create made for this app that still exist (app delete normally removes them)
env_roles() {
  local out r p
  out="$(aws iam list-roles --query 'Roles[].RoleName' --output text 2>/dev/null)" || return 1
  for r in $out; do for p in $ENV_ROLE_PREFIXES; do case "$r" in "$p"?*) printf '%s\n' "$r" ;; esac; done; done
}
# service_role_state -> present (at the path create uses) | absent | unknown
service_role_state() {
  local out
  if out="$(aws iam get-role --role-name "$SERVICE_ROLE" --query Role.Arn --output text 2>&1)"; then
    case "$out" in *":role/service-role/$SERVICE_ROLE") echo present ;; *) echo unknown ;; esac
  elif grep -q NoSuchEntity <<<"$out"; then echo absent
  else echo unknown; fi
}
# other_apps_exist -> exit 0 when any Amplify Gen 3 app exists, or a list fails, in the regions checked
other_apps_exist() {
  local r out
  for r in ${R069_AMPLIFY_REGIONS:-$REGION}; do
    out="$(aws amplifygen3 app list --region "$r" 2>&1)" || return 0
    grep -qF 'No apps found' <<<"$out" || return 0
  done
  return 1
}
SR_DESC="IAM role service-role/$SERVICE_ROLE (account-wide; create makes it and every Amplify Gen 3 app in the account uses it)"
report_service_role() { # report_service_role STATE
  case "$1" in
    absent) td_none "IAM role service-role/$SERVICE_ROLE" ;;
    present) td_kept "$SR_DESC" "not deleted; once no Amplify Gen 3 app uses it: $(td_cmd --cloud --delete-service-role)" ;;
    *) td_kept "IAM role $SERVICE_ROLE (could not read it, or it is not at service-role/)" "check it: aws iam get-role --role-name $SERVICE_ROLE" ;;
  esac
}
# cloud_check -> read-only report of the cloud leftovers. Never deletes.
cloud_check() {
  local g r
  if ! cloud_ready; then warn "Cloud not checked: no AWS credentials or region answered. Set AWS_PROFILE and AWS_REGION, then run --check again."; return 0; fi
  CLOUD_CHECKED=1
  case "$(app_state)" in
    present) td_found "Amplify app $APP in $REGION" ;;
    absent) td_none "Amplify app $APP in $REGION" ;;
    *) td_left "could not read Amplify app $APP in $REGION" "aws amplifygen3 app get --app $APP --region $REGION" ;;
  esac
  if g="$(app_log_groups)"; then
    if [[ -n "$g" ]]; then td_found "log groups $(words "$g")"; else td_none "log groups $LOG_PREFIX*"; fi
  else td_left "could not list log groups $LOG_PREFIX* in $REGION" "aws logs describe-log-groups --log-group-name-prefix $LOG_PREFIX --region $REGION"; fi
  if r="$(env_roles)"; then
    if [[ -n "$r" ]]; then td_found "IAM roles $(words "$r")"; else td_none "IAM roles Amplify-$APP-{preview,production}-role-*"; fi
  else td_left "could not list IAM roles" "aws iam list-roles --query 'Roles[].RoleName'"; fi
  report_service_role "$(service_role_state)"
}
# cloud_teardown REQUIRED -> delete the app, then its log groups; report the rest. REQUIRED=1 fails when no credentials answer.
cloud_teardown() {
  local s g x r
  if ! cloud_ready; then
    [[ "$1" == "1" ]] && die "No AWS credentials or region answered. Set AWS_PROFILE and AWS_REGION to the demo account, then run again."
    warn "Cloud not torn down: no AWS credentials or region answered. If you ran the cloud deploy: $(td_cmd --cloud)"
    return 0
  fi
  CLOUD_CHECKED=1
  s="$(app_state)"
  case "$s" in
    present)
      info "Deleting the Amplify app $APP in $REGION (every environment's database, rows and users, no snapshot)"
      aws amplifygen3 app delete --app "$APP" --yes --region "$REGION" || true
      s="$(app_state)"
      if [[ "$s" == "absent" ]]; then td_removed "Amplify app $APP in $REGION"; ok "Deleted the Amplify app $APP in $REGION"
      else CLOUD_LEFT=1; td_left "Amplify app $APP in $REGION" "aws amplifygen3 app delete --app $APP --yes --region $REGION"; fi ;;
    absent) td_none "Amplify app $APP in $REGION" ;;
    *) CLOUD_LEFT=1; td_left "could not read Amplify app $APP in $REGION" "aws amplifygen3 app get --app $APP --region $REGION" ;;
  esac
  # Log groups only once the app is gone: app delete keeps them, and a live app would write new ones.
  if [[ "$s" == "absent" ]]; then
    if g="$(app_log_groups)"; then
      for x in $g; do info "Deleting log group $x"; aws logs delete-log-group --log-group-name "$x" --region "$REGION" || true; done
      if x="$(app_log_groups)" && [[ -z "$x" ]]; then
        if [[ -n "$g" ]]; then td_removed "log groups $(words "$g")"; else td_none "log groups $LOG_PREFIX*"; fi
      else CLOUD_LEFT=1; td_left "log groups $(words "$x")" "aws logs delete-log-group --log-group-name NAME --region $REGION   # for each"; fi
    else CLOUD_LEFT=1; td_left "could not list log groups $LOG_PREFIX* in $REGION" "aws logs describe-log-groups --log-group-name-prefix $LOG_PREFIX --region $REGION"; fi
    if r="$(env_roles)"; then
      if [[ -n "$r" ]]; then CLOUD_LEFT=1; td_left "IAM roles $(words "$r") (app delete normally removes them)" "aws iam detach-role-policy --role-name ROLE --policy-arn arn:aws:iam::aws:policy/PowerUserAccess; aws iam delete-role --role-name ROLE"
      else td_none "IAM roles Amplify-$APP-{preview,production}-role-*"; fi
    else CLOUD_LEFT=1; td_left "could not list IAM roles" "aws iam list-roles --query 'Roles[].RoleName'"; fi
  fi
  s="$(service_role_state)"
  if [[ "$s" == "present" && "$DEL_SR" == "1" ]]; then
    if other_apps_exist; then
      td_kept "$SR_DESC" "an Amplify Gen 3 app still exists, or a list failed, in: ${R069_AMPLIFY_REGIONS:-$REGION}"
      return 0
    fi
    info "No Amplify Gen 3 app is left in ${R069_AMPLIFY_REGIONS:-$REGION}: deleting service-role/$SERVICE_ROLE"
    aws iam detach-role-policy --role-name "$SERVICE_ROLE" --policy-arn "$SERVICE_POLICY" || true
    aws iam delete-role --role-name "$SERVICE_ROLE" || true
    if [[ "$(service_role_state)" == "absent" ]]; then td_removed "IAM role service-role/$SERVICE_ROLE"; ok "Deleted service-role/$SERVICE_ROLE"
    else CLOUD_LEFT=1; td_left "IAM role service-role/$SERVICE_ROLE" "aws iam list-attached-role-policies --role-name $SERVICE_ROLE; detach each, then aws iam delete-role --role-name $SERVICE_ROLE"; fi
  else report_service_role "$s"; fi
}

if [[ "$CLOUD" == "1" && "$CHECK" == "0" && "$ALL" == "0" ]]; then
  cloud_teardown 1
  [[ "$CLOUD_LEFT" == "0" ]] || die "Cloud teardown incomplete (see above)."
  ok "Cloud teardown complete in $REGION: no app $APP, no $LOG_PREFIX* log groups, no environment roles."
  exit 0
fi

# ---------------------------------------------------------------- --check
if [[ "$CHECK" == "1" ]]; then
  found=0
  td_found() { found=1; _td FOUND "$1"; log "  found: $1"; }
  td_left() { found=1; _td LEFT "$1" "$2"; warn "Still there: $1. To remove it: $2"; }
  cloud_check
  if docker_ready; then
    report_present containers "$(r069_names c)"; report_present volumes "$(r069_names v)"; report_present networks "$(r069_names n)"
  else
    td_left "$DOCKER_LEFT_DESC" "$DOCKER_LEFT_STEPS"
  fi
  pids="$(dev_pids)"
  if [[ -n "$pids" ]]; then td_found "notes dev server on :3000 (pid $(printf '%s' "$pids" | tr '\n' ' '))"; else td_none "notes dev server on :3000 (started from the staged folders)"; fi
  if [[ -d "$WORK_ROOT" ]]; then td_found "staged copies in $WORK_ROOT ($(du -sh "$WORK_ROOT" 2>/dev/null | awk '{print $1}'))"; else td_none "staged copies in $WORK_ROOT"; fi
  if [[ -f "$HERE/out/emulator-started" ]]; then td_found "Emulator this demo started on port $PORT"; else td_none "Emulator this demo started on port $PORT"; fi
  if [[ -e "$HERE/out" ]]; then td_found "run output in $HERE/out"; else td_none "run output in $HERE/out"; fi
  for d in node_modules dist; do if [[ -e "$HERE/$d" ]]; then log "  not touched: $HERE/$d (yours to keep or delete)"; fi; done
  if [[ "$found" == "0" ]]; then
    if [[ "$CLOUD_CHECKED" == "1" ]]; then
      ok "Nothing left: no R069 containers, volumes, networks, dev server, staged copies or run output, and no app $APP, log groups or environment roles in $REGION."
    else
      ok "Nothing left: no R069 containers, volumes, networks, dev server, staged copies or run output (cloud not checked)."
    fi
  fi
  exit 0
fi

# ---------------------------------------------------------------- teardown (default and --all)
kept=0
DOCK=0; docker_ready && DOCK=1
had_work=0; [[ -d "$WORK_ROOT" ]] && had_work=1
had_c=""; had_v=""; had_n=""
if [[ "$DOCK" == "1" ]]; then had_c="$(r069_names c)"; had_v="$(r069_names v)"; had_n="$(r069_names n)"; fi
had_pids="$(dev_pids)"
if [[ -d "$WORK_ROOT" || "$ALL" == "1" ]]; then
  if [[ "$DOCK" != "1" ]]; then
    warn "Docker is not answering, so the local stack cannot be destroyed now. Start Docker and run ./teardown.sh again."
    kept=1
    [[ "$ALL" == "1" ]] && td_left "$DOCKER_LEFT_DESC" "$DOCKER_LEFT_STEPS"
  else
    for d in $(staged_dirs); do
      info "Stopping the dev server and the local stack staged in $d"
      ( cd "$d" && aws amplifygen3 local stop >/dev/null 2>&1 ) || true   # destroy alone leaves the dev server running
      if ! ( cd "$d" && aws amplifygen3 local destroy --yes ); then
        warn "local destroy failed in $d; keeping it so you can retry (docker ps -a | grep amplify_r069-notes)"
        kept=1
      fi
    done
    if [[ "$ALL" == "1" ]]; then
      # anything the CLI left behind (for example when its staged folder is gone): remove by name
      for pid in $(dev_pids); do kill "$pid" 2>/dev/null || true; done
      # Only objects the ownership ledger lists are removed by name. A match that is not listed is reported below
      # with the command to run yourself.
      for n in $(owned_names c); do with_timeout 60 docker rm -f -v "$n" >/dev/null 2>&1 || true; done
      for n in $(owned_names v); do with_timeout 30 docker volume rm "$n" >/dev/null 2>&1 || true; done
      for n in $(owned_names n); do with_timeout 30 docker network rm "$n" >/dev/null 2>&1 || true; done
      if [[ -z "$(r069_names c)$(r069_names v)$(r069_names n)" ]]; then kept=0; fi
      report_kind c containers "$had_c" "rm -f -v"; report_kind v volumes "$had_v" "volume rm"; report_kind n networks "$had_n" "network rm"
    fi
  fi
else
  info "Nothing staged in $WORK_ROOT: no local stack to destroy"
fi
if [[ "$ALL" != "1" && "$DOCK" == "1" ]]; then
  # `local destroy` can succeed and still leave an object behind (seen: the amplify_r069-notes-<suffix>_net network),
  # and a run whose folder is gone leaves its objects too. Report them instead of PASS. When run.sh recorded one,
  # keep the ledger and the workdir so ./teardown.sh --all --yes removes it.
  report_kind c containers "$had_c" "rm -f -v"; report_kind v volumes "$had_v" "volume rm"; report_kind n networks "$had_n" "network rm"
  if [[ -n "$(owned_names c)$(owned_names v)$(owned_names n)" ]]; then kept=1; fi
fi

if [[ "$ALL" == "1" ]]; then
  cloud_teardown 0
  left_p="$(dev_pids)"
  if [[ -n "$left_p" ]]; then td_left "notes dev server on :3000 (pid $(printf '%s' "$left_p" | tr '\n' ' '))" "kill $(printf '%s' "$left_p" | tr '\n' ' ')"
  elif [[ -n "$had_pids" ]]; then td_removed "notes dev server on :3000 (pid $(printf '%s' "$had_pids" | tr '\n' ' '))"
  else td_none "notes dev server on :3000 (started from the staged folders)"; fi
fi

if [[ -d "$WORK_ROOT" && "$kept" == "0" ]]; then
  case "$WORK_ROOT" in
    */R069-work)
      if workdir_is_ours; then info "Removing $WORK_ROOT"; rm -r "$WORK_ROOT"
      else warn "Not deleting $WORK_ROOT: it has no run pointer from this demo (no 'current' file). Check it, then remove it yourself."; fi ;;
    *) warn "Not deleting custom workdir $WORK_ROOT; remove it yourself if you no longer need it." ;;
  esac
fi
# The ownership ledger goes once none of the objects it lists still exist.
if [[ -f "$OWNED_FILE" && "$DOCK" == "1" && -z "$(owned_names c)$(owned_names v)$(owned_names n)" ]]; then rm -f "$OWNED_FILE"; fi
if [[ "$ALL" == "1" ]]; then
  if [[ -d "$WORK_ROOT" ]]; then
    case "$WORK_ROOT" in
      */R069-work) td_left "staged copies in $WORK_ROOT (kept because the local stack could not be destroyed)" "$(td_cmd --all --yes)" ;;
      *) td_left "staged copies in custom workdir $WORK_ROOT (not deleted automatically)" "find \"$WORK_ROOT\" -depth -delete" ;;
    esac
  elif [[ "$had_work" == "1" ]]; then td_removed "staged copies in $WORK_ROOT"
  else td_none "staged copies in $WORK_ROOT"; fi
fi

if [[ -f "$HERE/out/emulator-started" ]]; then
  info "Stopping the Emulator this demo started on port $PORT"
  "$HERE/../_shared/emulator/stop-emulator.sh" "$PORT" || true
  rm -f "$HERE/out/emulator-started"
  if [[ "$ALL" == "1" ]]; then
    if [[ "$DOCK" != "1" ]]; then td_left "$DOCKER_LEFT_DESC" "$DOCKER_LEFT_STEPS"
    elif with_timeout 10 docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$ENAME"; then td_left "Emulator container $ENAME" "docker stop $ENAME"
    else td_removed "Emulator this demo started on port $PORT"; fi
  fi
elif [[ "$ALL" == "1" ]]; then td_none "Emulator this demo started on port $PORT"; fi

# Only out/ is this demo's own. node_modules/ and dist/ may be yours (a copy used in a real project): left alone.
had_out=0; [[ -e "$HERE/out" ]] && had_out=1
rm -rf "$HERE/out"
for d in node_modules dist; do if [[ -e "$HERE/$d" ]]; then log "Not touched: $HERE/$d (yours to keep or delete)"; fi; done
if [[ "$ALL" == "1" ]]; then
  if [[ "$had_out" == "1" ]]; then td_removed "run output in $HERE/out"; else td_none "run output in $HERE/out"; fi
  exit 0
fi
[[ "$kept" == "0" && "$DOCKER_LEFT" == "0" ]] || die "Teardown incomplete (see above)."
ok "Teardown complete."
