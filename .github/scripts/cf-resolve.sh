#!/usr/bin/env bash
# Decide which states cf-deploy builds, and for which environment.
# Fail-closed (IH-STATE review C5/M1). Inputs come from the environment only:
#   EVENT        github.event_name (workflow_dispatch | push)
#   REF          github.ref (full, e.g. refs/heads/main)
#   IN_STATES    dispatch input: comma-separated slugs or "all"
#   IN_ENV       dispatch input: pilot | production
#   CUTOVER_STATES             repo variable: states auto-deployed on push to main
#   PRODUCTION_ALLOWED_STATES  repo variable: Dave's production allowlist (no default)
#   GA_ID        repo variable NEXT_PUBLIC_GA_ID
#   REGISTRY     path to deploy/states.json
#   OUT          file to append key=value outputs to (GITHUB_OUTPUT)
# Rules:
#   * Production only from refs/heads/main (push or dispatch).
#   * Production needs a non-empty, well-formed allowlist; every state must be
#     in it AND productionEligible in the registry. No silent defaults.
#   * A malformed list rejects the whole run (nothing is partially deployed).
#   * Pilot runs only from a dispatch or the task4-cf-pilot branch.
set -euo pipefail
: "${EVENT:=}" "${REF:=}" "${IN_STATES:=}" "${IN_ENV:=}" "${CUTOVER_STATES:=}"
: "${PRODUCTION_ALLOWED_STATES:=}" "${GA_ID:=}" "${REGISTRY:=deploy/states.json}" "${OUT:=/dev/stdout}"

die() { echo "::error::$*" >&2; exit 1; }

[ -f "$REGISTRY" ] || die "registry $REGISTRY not found"
KNOWN="$(jq -r '.states | keys[]' "$REGISTRY")" || die "registry $REGISTRY is not valid JSON"
[ -n "$KNOWN" ] || die "registry has no states"

# parse_list <label> <value> [noall]: prints sorted unique slugs, or exits on any bad token.
# Whitespace is trimmed around tokens only ("ohio, texas" is fine; "o hio" is rejected, re-review).
parse_list() {
  local label="$1" raw="$2"
  # round 2: one line only; whitespace allowed only around commas and at the ends;
  # no empty tokens, no leading or trailing comma ("o hio", ",ohio", "ohio," are all rejected)
  [[ "$raw" == *$'\n'* || "$raw" == *$'\r'* ]] && die "$label is malformed: contains a line break"
  raw="$(sed -E 's/[ \t]*,[ \t]*/,/g; s/^[ \t]+//; s/[ \t]+$//' <<<"$raw")"
  [ -z "$raw" ] && return 0
  if [ "$raw" = "all" ]; then
    [ "${3:-}" = "noall" ] && die "$label may not be 'all'; list the states explicitly"
    echo "$KNOWN"; return 0
  fi
  [[ "$raw" =~ ^[a-z]+(,[a-z]+)*$ ]] || die "$label is malformed: '$2' (expected e.g. ohio,texas)"
  local s
  for s in ${raw//,/ }; do
    grep -qx "$s" <<<"$KNOWN" || die "$label names unknown state '$s'"
  done
  tr ',' '\n' <<<"$raw" | sort -u
}

skip=0
if [ "$EVENT" = "workflow_dispatch" ]; then
  env="$IN_ENV"
  states="$(parse_list "states input" "$IN_STATES")"
  [ -n "$states" ] || die "no states given"
elif [ "$EVENT" = "push" ] && [ "$REF" = "refs/heads/task4-cf-pilot" ]; then
  env="pilot"; states="ohio"
elif [ "$EVENT" = "push" ] && [ "$REF" = "refs/heads/main" ]; then
  env="production"
  states="$(parse_list CUTOVER_STATES "$CUTOVER_STATES")"
  if [ -z "$states" ]; then
    echo "::notice::CUTOVER_STATES is empty: push to main deploys nothing to Cloudflare."
    skip=1
  fi
else
  die "unsupported trigger: event='$EVENT' ref='$REF'"
fi

case "$env" in
  pilot)
    preview=1; ga="" ;;
  production)
    preview=0; ga="$GA_ID"
    [ "$REF" = "refs/heads/main" ] || die "production deploys only from refs/heads/main (got '$REF')"
    if [ "$skip" = 0 ]; then
      allowed="$(parse_list PRODUCTION_ALLOWED_STATES "$PRODUCTION_ALLOWED_STATES" noall)"
      [ -n "$allowed" ] || die "PRODUCTION_ALLOWED_STATES is empty or unset; refusing production"
      for s in $states; do
        grep -qx "$s" <<<"$allowed" || die "'$s' is not in PRODUCTION_ALLOWED_STATES"
        [ "$(jq -r --arg s "$s" '.states[$s].productionEligible' "$REGISTRY")" = "true" ] \
          || die "'$s' is not productionEligible in $REGISTRY ($(jq -r --arg s "$s" '.states[$s].hold // "no reason recorded"' "$REGISTRY"))"
      done
      # M1 (round 2): a push to main deploys only states already cut over (registry phase
      # "cloudflare"), so its custom domain is always verified. Pre-cutover production deploys
      # are dispatched by hand.
      if [ "$EVENT" = "push" ]; then
        for s in $states; do
          [ "$(jq -r --arg s "$s" '.states[$s].phase' "$REGISTRY")" = "cloudflare" ] \
            || die "CUTOVER_STATES lists '$s' but its registry phase is not 'cloudflare'; update deploy/states.json in the cutover change"
        done
      fi
      [[ "$ga" =~ ^G-[A-Z0-9]{4,}$ ]] || die "NEXT_PUBLIC_GA_ID is unset or malformed; refusing a production build without analytics"
    fi
    ;;
  *) die "unknown env '$env'" ;;
esac

{
  if [ -n "$states" ]; then echo "states=$(printf '%s\n' $states | jq -R . | jq -cs .)"; else echo 'states=[]'; fi
  echo "env=$env"; echo "preview=$preview"; echo "ga=$ga"; echo "skip=$skip"
} >> "$OUT"
echo "env=$env states=[$(echo $states)] skip=$skip" >&2
