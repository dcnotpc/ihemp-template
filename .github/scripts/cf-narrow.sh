#!/usr/bin/env bash
# Push to main: deploy only the cut-over states this change affects (Dave 2026-12-14).
# For each state from cf-resolve, compare the commit LIVE on that site (its build marker
# /ihemp-build.json, written only by a verified production deploy) with this commit, and keep the
# state if affected-states.mjs says the difference touches it. Fails safe: no marker, a marker
# for another state/env, an unknown commit, any error, or "[build all]" in the commit message
# keeps the state. So a failed or skipped earlier deploy is retried automatically.
# Inputs (env): STATES (JSON array), REGISTRY, HEAD_SHA, COMMIT_MSG, OUT (GITHUB_OUTPUT file).
# Test hook: MARKER_DIR=<dir> reads <dir>/<state>.json instead of the live marker.
set -uo pipefail
: "${STATES:?}" "${REGISTRY:?}" "${HEAD_SHA:?}" "${OUT:?}" "${COMMIT_MSG:=}" "${MARKER_DIR:=}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
keep=(); dropped=()
note() { echo "cf-narrow: $*"; }

marker() { # <state> <domain> -> marker JSON on stdout
  if [ -n "$MARKER_DIR" ]; then cat "$MARKER_DIR/$1.json" 2>/dev/null
  else curl -fsS --max-time 15 -H 'Cache-Control: no-cache' "https://$2/ihemp-build.json?v=narrow-$HEAD_SHA" 2>/dev/null; fi
}

for s in $(jq -r '.[]' <<<"$STATES"); do
  case "$COMMIT_MSG" in *"[build all]"*) keep+=("$s"); note "$s: [build all] in commit message"; continue;; esac
  domain="$(jq -r --arg s "$s" '.states[$s].domain // empty' "$REGISTRY")"
  m="$(marker "$s" "$domain")"
  live="$(jq -r --arg s "$s" 'select(.state==$s and .env=="production") | .sha // empty' <<<"$m" 2>/dev/null)"
  if ! [[ "$live" =~ ^[0-9a-f]{40}$ ]]; then keep+=("$s"); note "$s: no usable live build marker, deploying"; continue; fi
  if [ "$live" = "$HEAD_SHA" ]; then dropped+=("$s"); note "$s: already live at ${HEAD_SHA:0:7}"; continue; fi
  git cat-file -e "${live}^{commit}" 2>/dev/null || git fetch --quiet --no-tags --depth=1 origin "$live" 2>/dev/null \
    || { keep+=("$s"); note "$s: live commit ${live:0:7} not found, deploying"; continue; }
  res="$(node "$HERE/affected-states.mjs" --base "$live" --head "$HEAD_SHA" --mode cloudflare --registry "$REGISTRY" 2>/dev/null)" \
    || { keep+=("$s"); note "$s: change analysis failed, deploying"; continue; }
  if jq -e --arg s "$s" '.all or (.states | index($s))' <<<"$res" >/dev/null 2>&1; then
    keep+=("$s"); note "$s: affected since ${live:0:7} ($(jq -r '.reasons[0] // ""' <<<"$res"))"
  else
    dropped+=("$s"); note "$s: not affected since ${live:0:7}, skipping"
  fi
done

json="$(printf '%s\n' "${keep[@]}" | jq -R . | jq -sc 'map(select(length>0))')"
echo "states=$json" >> "$OUT"
if [ "$json" = "[]" ]; then echo "skip=1" >> "$OUT"; else echo "skip=0" >> "$OUT"; fi
echo "### Affected states: ${keep[*]:-none} (skipped: ${dropped[*]:-none})" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
