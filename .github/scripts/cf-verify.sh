#!/usr/bin/env bash
# Verify one deployed state (IH-STATE review H1/H2/M1). Fails unless every URL
# serves THIS run's build: the build marker /ihemp-build.json must match the
# expected state, commit and run, so stale Vercel content, a previous Worker
# version or another state's build all fail.
#
# Environment:
#   STATE, ENV (pilot|production), EXPECT_SHA, EXPECT_RUN, GA_ID (production)
#   REGISTRY            deploy/states.json
#   CLOUDFLARE_API_TOKEN, CLOUDFLARE_ACCOUNT_ID   for the workers.dev lookup
#   WORKERS_DEV_URL     optional override (tests); skips the API lookup
#   CUSTOM_URL          optional override of https://<domain> (tests)
#   MARKER_TRIES, MARKER_WAIT   retry budget while the edge propagates (default 6 x 10 s)
#   CONFIRM_PASSES, CONFIRM_WAIT  after the first match, require this many consecutive matches
#                 spaced CONFIRM_WAIT s apart (default 3 x 20 s). Seen 2026-12-14: right after a
#                 pilot deploy one edge location still served the previous version.
set -euo pipefail
: "${STATE:?}" "${ENV:?}" "${EXPECT_SHA:?}" "${EXPECT_RUN:?}" "${GA_ID:=}"
: "${REGISTRY:=deploy/states.json}" "${MARKER_TRIES:=6}" "${MARKER_WAIT:=10}" "${CONFIRM_PASSES:=3}" "${CONFIRM_WAIT:=20}"

fail() { echo "FAIL: $*" >&2; exit 1; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

entry="$(jq -c --arg s "$STATE" '.states[$s] // empty' "$REGISTRY")"
[ -n "$entry" ] || fail "state '$STATE' not in $REGISTRY"
DOMAIN="$(jq -r .domain <<<"$entry")"
WORKER="$(jq -r .worker <<<"$entry")"
PHASE="$(jq -r .phase <<<"$entry")"
[ "$ENV" = "pilot" ] && WORKER="${WORKER}-pilot"

# GET <url> <name>: writes $TMP/<name>.{body,hdr}; prints the status code
get() {
  curl -sS --max-time 20 -o "$TMP/$2.body" -D "$TMP/$2.hdr" -w '%{http_code}' "$1" || echo 000
}

cf_api() {
  curl -sS --max-time 20 -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
    "https://api.cloudflare.com/client/v4/accounts/$CLOUDFLARE_ACCOUNT_ID/$1"
}

URLS=(); KINDS=()   # KINDS: workers.dev | custom (decides the X-Robots-Tag rule below)
if [ -n "${WORKERS_DEV_URL:-}" ]; then
  URLS+=("$WORKERS_DEV_URL"); KINDS+=(workers.dev)
else
  : "${CLOUDFLARE_API_TOKEN:?}" "${CLOUDFLARE_ACCOUNT_ID:?}"
  acct="$(cf_api workers/subdomain)"
  [ "$(jq -r .success <<<"$acct")" = "true" ] || fail "account workers.dev subdomain lookup failed: $(jq -c .errors <<<"$acct")"
  SUB="$(jq -r '.result.subdomain // empty' <<<"$acct")"
  [ -n "$SUB" ] || fail "account has no workers.dev subdomain"
  scr="$(cf_api "workers/scripts/$WORKER/subdomain")"
  [ "$(jq -r .success <<<"$scr")" = "true" ] || fail "workers.dev status lookup failed for $WORKER: $(jq -c .errors <<<"$scr")"
  if [ "$(jq -r .result.enabled <<<"$scr")" = "true" ]; then
    URLS+=("https://${WORKER}.${SUB}.workers.dev"); KINDS+=(workers.dev)
  elif [ "$ENV" = "pilot" ] || [ "$PHASE" != "cloudflare" ]; then
    fail "$WORKER has workers.dev disabled and no custom domain to verify"
  fi
fi
if [ "$ENV" = "production" ] && [ "$PHASE" = "cloudflare" ]; then
  URLS+=("${CUSTOM_URL:-https://$DOMAIN}"); KINDS+=(custom)
fi

for idx in "${!URLS[@]}"; do
  URL="${URLS[$idx]}"; KIND="${KINDS[$idx]}"
  # 1. Exact build marker (retry while the new version propagates)
  ok=0
  for i in $(seq 1 "$MARKER_TRIES"); do
    code="$(get "$URL/ihemp-build.json?v=$EXPECT_RUN" marker)"
    if [ "$code" = "200" ] && jq -e --arg s "$STATE" --arg c "$EXPECT_SHA" --arg r "$EXPECT_RUN" --arg e "$ENV" \
         '.state == $s and .sha == $c and .run == $r and .env == $e' "$TMP/marker.body" >/dev/null 2>&1; then
      ok=1; break
    fi
    [ "$i" -lt "$MARKER_TRIES" ] && sleep "$MARKER_WAIT"
  done
  [ "$ok" = 1 ] || fail "$URL does not serve this build (HTTP $code; marker $(head -c 200 "$TMP/marker.body" 2>/dev/null))"
  for i in $(seq 2 "$CONFIRM_PASSES"); do
    sleep "$CONFIRM_WAIT"
    code="$(get "$URL/ihemp-build.json?v=$EXPECT_RUN-$i" marker)"
    [ "$code" = "200" ] && jq -e --arg s "$STATE" --arg c "$EXPECT_SHA" --arg r "$EXPECT_RUN" --arg e "$ENV" \
         '.state == $s and .sha == $c and .run == $r and .env == $e' "$TMP/marker.body" >/dev/null 2>&1 \
      || fail "$URL served this build, then not on confirmation $i (HTTP $code): propagation not settled"
  done

  # 2. Home, robots, sitemap, 404
  [ "$(get "$URL/" home)" = "200" ] || fail "home not 200 on $URL"
  [ "$(get "$URL/robots.txt" robots)" = "200" ] || fail "robots.txt not 200 on $URL"
  [ "$(get "$URL/__ihemp-missing-$EXPECT_RUN" missing)" = "404" ] || fail "missing page does not return 404 on $URL"
  # round 3: only the "User-agent: *" group decides whether everything is blocked (a rule for one bot is not)
  robots_disallow_all() {
    tr -d '\r' < "$TMP/robots.body" | awk '
      BEGIN { star = 0; ingroup = 0; hit = 0 }
      { line = $0; sub(/#.*/, "", line); gsub(/^[ \t]+|[ \t]+$/, "", line) }
      line == "" { next }
      tolower(line) ~ /^user-agent:/ {
        if (!ingroup) { star = 0; ingroup = 1 }
        a = line; sub(/^[^:]*:[ \t]*/, "", a); if (a == "*") star = 1; next }
      { ingroup = 0 }
      star && tolower(line) ~ /^disallow:[ \t]*\/[ \t]*$/ { hit = 1 }
      END { exit hit ? 0 : 1 }'
  }
  meta_noindex() { grep -qiE '<meta[^>]*name="robots"[^>]*noindex' "$TMP/home.body"; }
  hdr_noindex() { tr -d '\r' < "$TMP/$1.hdr" | grep -qiE '^x-robots-tag:.*noindex'; }

  # 3. Dave 2026-12-14: a workers.dev address is never indexable (X-Robots-Tag from out/_headers);
  #    a custom domain must never carry that header.
  if [ "$KIND" = workers.dev ]; then
    for f in home robots; do hdr_noindex "$f" || fail "$f response on $URL lacks X-Robots-Tag: noindex (workers.dev must not be indexed)"; done
  else
    ! hdr_noindex home || fail "X-Robots-Tag noindex on custom domain $URL"
  fi

  if [ "$ENV" = "pilot" ]; then
    robots_disallow_all || fail "pilot robots.txt is not disallow-all on $URL"
    meta_noindex || fail "pilot home page has no noindex meta tag on $URL"
    ! grep -qi 'googletagmanager' "$TMP/home.body" || fail "GA tag on pilot $URL"
  else
    ! robots_disallow_all || fail "production robots.txt blocks indexing on $URL"
    tr -d '\r' < "$TMP/robots.body" | grep -qx "Sitemap: https://$DOMAIN/sitemap.xml" || fail "robots.txt sitemap line is not https://$DOMAIN/sitemap.xml on $URL"
    ! meta_noindex || fail "noindex meta tag in the production build on $URL"
    [ -n "$GA_ID" ] && grep -qF "$GA_ID" "$TMP/home.body" || fail "GA id $GA_ID missing on $URL"
    grep -qiE "<link[^>]*rel=\"canonical\"[^>]*href=\"https://$DOMAIN/?\"" "$TMP/home.body" || fail "home canonical is not https://$DOMAIN on $URL"
    [ "$(get "$URL/sitemap.xml" sitemap)" = "200" ] || fail "sitemap.xml not 200 on $URL"
    [ "$KIND" != workers.dev ] || hdr_noindex sitemap || fail "sitemap on $URL lacks X-Robots-Tag: noindex"
    # round 2: locations may span lines; strip whitespace (URLs contain none) before extracting
    tr -d ' \t\r\n' < "$TMP/sitemap.body" | grep -oE '<loc>[^<]*</loc>' > "$TMP/locs" || true
    [ -s "$TMP/locs" ] || fail "sitemap lists no URLs on $URL"
    # every <loc> must be on exactly this host (no mixed or longer hosts)
    bad="$(grep -vE "^<loc>https://${DOMAIN//./\\.}(/[^<]*)?</loc>$" "$TMP/locs" | head -1 || true)"
    [ -z "$bad" ] || fail "sitemap lists a URL on another host: $bad"
  fi
  echo "Verified $URL ($STATE $ENV ${EXPECT_SHA:0:7} run $EXPECT_RUN)"
done
