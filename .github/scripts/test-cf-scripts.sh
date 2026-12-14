#!/usr/bin/env bash
# Offline tests for cf-resolve.sh and cf-verify.sh (no Cloudflare, no network:
# a local python http.server stands in for the Worker).
# Run from the repo root: bash .github/scripts/test-cf-scripts.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
R="$ROOT/.github/scripts/cf-resolve.sh"; V="$ROOT/.github/scripts/cf-verify.sh"
REG="$ROOT/deploy/states.json"
pass=0; failn=0
ok()  { pass=$((pass+1)); }
bad() { failn=$((failn+1)); echo "NOT OK: $*"; }

# expect <pass|fail> <description> <env assignments...>
resolve() {
  local want="$1" desc="$2"; shift 2
  local out; out="$(mktemp)"
  if env -i PATH="$PATH" REGISTRY="$REG" OUT="$out" "$@" bash "$R" >/dev/null 2>&1; then got=pass; else got=fail; fi
  [ "$got" = "$want" ] && ok || bad "resolve: $desc (wanted $want, got $got)"
  RESULT="$(cat "$out")"; rm -f "$out"
}
MAIN=refs/heads/main; GA=G-44PZCDXHG4
CUTREG="$(mktemp)"; jq '.states.ohio.phase="cloudflare"' "$REG" > "$CUTREG"   # Ohio after its DNS cutover
resolve pass "empty CUTOVER push to main skips"   EVENT=push REF=$MAIN PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
grep -q 'skip=1' <<<"$RESULT" && grep -q 'states=\[\]' <<<"$RESULT" && ok || bad "empty cutover must output skip=1 states=[]"
resolve pass "pilot branch push = pilot ohio"     EVENT=push REF=refs/heads/task4-cf-pilot
grep -q 'env=pilot' <<<"$RESULT" && grep -q 'states=\["ohio"\]' <<<"$RESULT" && ok || bad "pilot branch output"
resolve pass "production ohio dispatch from main" EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=ohio PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
grep -q 'ga=G-44PZCDXHG4' <<<"$RESULT" && grep -q 'preview=0' <<<"$RESULT" && ok || bad "production outputs"
resolve pass "cutover ohio on push to main"       EVENT=push REF=$MAIN CUTOVER_STATES=ohio PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA REGISTRY=$CUTREG
resolve pass "pilot dispatch from a topic branch" EVENT=workflow_dispatch REF=refs/heads/task5-ohio-prod IN_ENV=pilot IN_STATES="ohio, texas"
grep -q 'states=\["ohio","texas"\]' <<<"$RESULT" && ok || bad "whitespace-tolerant list"
resolve fail "production dispatch from topic ref" EVENT=workflow_dispatch REF=refs/heads/task5-ohio-prod IN_ENV=production IN_STATES=ohio PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
resolve fail "production dispatch from a tag"     EVENT=workflow_dispatch REF=refs/tags/v1 IN_ENV=production IN_STATES=ohio PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
resolve fail "production texas not allowed"       EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=texas PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
resolve fail "production ohio+texas"              EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=ohio,texas PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
resolve fail "production all"                     EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=all PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
resolve fail "missing allowlist (no default)"     EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=ohio GA_ID=$GA
resolve fail "cutover without allowlist"          EVENT=push REF=$MAIN CUTOVER_STATES=ohio GA_ID=$GA
resolve fail "ihempmi.com (michigan) not in the Ohio-only allowlist" EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=michigan PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
resolve pass "ihempmi.com pilot allowed"          EVENT=workflow_dispatch REF=$MAIN IN_ENV=pilot IN_STATES=michigan
resolve fail "all = 17 states incl. michigan, Ohio-only allowlist" EVENT=push REF=$MAIN CUTOVER_STATES=all PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
HELD="$(mktemp)"; jq '.states.texas.productionEligible=false | .states.texas.hold="test hold"' "$REG" > "$HELD"
if env -i PATH="$PATH" REGISTRY="$HELD" OUT=/dev/null EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=texas PRODUCTION_ALLOWED_STATES=ohio,texas GA_ID=$GA bash "$R" >/dev/null 2>&1; then bad "held state deployed"; else ok; fi; rm -f "$HELD"
[ "$(jq '.states|length' "$REG")" = 17 ] && ok || bad "registry must list 17 states"
[ "$(jq -r '.states.michigan.domain' "$REG")" = ihempmi.com ] && ok || bad "michigan domain must be ihempmi.com"
! grep -q ihempmichigan.com <(jq -r '.states[].domain' "$REG") && ok || bad "ihempmichigan.com must never be a deploy domain"
resolve fail "missing GA"                         EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=ohio PRODUCTION_ALLOWED_STATES=ohio
resolve fail "malformed GA"                       EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=ohio PRODUCTION_ALLOWED_STATES=ohio GA_ID='G-1;x'
resolve fail "injection-looking list"             EVENT=workflow_dispatch REF=$MAIN IN_ENV=pilot IN_STATES='ohio;rm -rf /'
resolve fail "empty element"                      EVENT=workflow_dispatch REF=$MAIN IN_ENV=pilot IN_STATES='ohio,,texas'
resolve fail "uppercase slug"                     EVENT=workflow_dispatch REF=$MAIN IN_ENV=pilot IN_STATES=Ohio
resolve fail "unknown state"                      EVENT=workflow_dispatch REF=$MAIN IN_ENV=pilot IN_STATES=ohio,newyork
resolve fail "domain-looking slug"                EVENT=workflow_dispatch REF=$MAIN IN_ENV=pilot IN_STATES=ihempmi.com
resolve fail "malformed allowlist rejects run"    EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=ohio PRODUCTION_ALLOWED_STATES='ohio texas;' GA_ID=$GA
resolve fail "empty dispatch list"                EVENT=workflow_dispatch REF=$MAIN IN_ENV=pilot IN_STATES=''
resolve fail "push to another branch"             EVENT=push REF=refs/heads/feature CUTOVER_STATES=ohio PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
resolve fail "unknown env"                        EVENT=workflow_dispatch REF=$MAIN IN_ENV=staging IN_STATES=ohio
# re-review 2026-12-14 (C5): trim around tokens only; no 'all' in the production allowlist
resolve fail "space inside a name ('o hio')"      EVENT=workflow_dispatch REF=$MAIN IN_ENV=pilot IN_STATES='o hio'
resolve fail "'a ll' is not all"                  EVENT=workflow_dispatch REF=$MAIN IN_ENV=pilot IN_STATES='a ll'
resolve pass "spaces around tokens are trimmed"   EVENT=workflow_dispatch REF=$MAIN IN_ENV=pilot IN_STATES=' ohio , michigan '
resolve fail "empty token rejected"               EVENT=workflow_dispatch REF=$MAIN IN_ENV=pilot IN_STATES='ohio,,texas'
resolve fail "leading comma rejected"             EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=',ohio' PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
resolve fail "trailing comma rejected"            EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES='ohio,' PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
resolve fail "line break rejected"                EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=$'ohio\nbad' PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
resolve fail "allowlist with line break rejected" EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=ohio PRODUCTION_ALLOWED_STATES=$'ohio\ntexas' GA_ID=$GA
resolve fail "M1: cutover push of a vercel-phase state refused" EVENT=push REF=$MAIN CUTOVER_STATES=ohio PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
resolve pass "M1: hand dispatch before cutover allowed"          EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=ohio PRODUCTION_ALLOWED_STATES=ohio GA_ID=$GA
resolve fail "allowlist 'all' refused"            EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=ohio PRODUCTION_ALLOWED_STATES=all GA_ID=$GA
resolve pass "allowlist with spaces trimmed"      EVENT=workflow_dispatch REF=$MAIN IN_ENV=production IN_STATES=ohio PRODUCTION_ALLOWED_STATES=' ohio ' GA_ID=$GA

# ---------- cf-verify.sh against a local server ----------
W="$(mktemp -d)"; trap 'kill $SRV 2>/dev/null; rm -rf "$W"' EXIT
PORT=$((20000 + RANDOM % 20000))
mksite() { # mksite <dir> <state> <sha> <run> <env> <variant>
  local d="$W/$1"; mkdir -p "$d"
  local dom; dom="$(jq -r --arg s "$2" '.states[$s].domain' "$REG")"
  [ "$6" != nomarker ] && jq -n --arg state "$2" --arg sha "$3" --arg run "$4" --arg env "$5" '{state:$state,sha:$sha,run:$run,env:$env}' > "$d/ihemp-build.json"
  if [ "$5" = pilot ]; then
    printf 'User-Agent: *\nDisallow: /\n' > "$d/robots.txt"
    echo '<html><head><meta name="robots" content="noindex"></head></html>' > "$d/index.html"
  else
    [ "$6" = norobots ] || printf 'User-Agent: *\nAllow: /\n\nSitemap: https://%s/sitemap.xml\n' "$dom" > "$d/robots.txt"
    [ "$6" = onebot ] && printf 'User-agent: BadBot\nDisallow: /\n\nUser-agent: *\nAllow: /\n\nSitemap: https://%s/sitemap.xml\n' "$dom" > "$d/robots.txt"
    [ "$6" = blockrobots ] && printf 'User-Agent: *\nDisallow: /\n\nSitemap: https://%s/sitemap.xml\n' "$dom" > "$d/robots.txt"
    local canon="https://$dom"; [ "$6" = badcanon ] && canon="https://ihemp-ohio.vercel.app"
    local ga='<script src="https://www.googletagmanager.com/gtag/js?id=G-44PZCDXHG4"></script>'; [ "$6" = noga ] && ga=""
    echo "<html><head><link rel=\"canonical\" href=\"$canon\"/>$ga</head></html>" > "$d/index.html"
    echo "<urlset><url><loc>https://$dom/</loc></url></urlset>" > "$d/sitemap.xml"
    [ "$6" = multimap ] && printf '<urlset><url><loc>\n  https://%s/a\n</loc></url><url><loc>\n https://%s.evil.example/x\n</loc></url></urlset>\n' "$dom" "$dom" > "$d/sitemap.xml"
    [ "$6" = mixedmap ] && echo "<urlset><url><loc>https://$dom/</loc></url><url><loc>https://$dom.evil.example/x</loc></url></urlset>" > "$d/sitemap.xml"
  fi
}
SHA=b703f20e502ec4bd41d659898cd5217d523af2fa; RUN=12345
mksite good      ohio  $SHA $RUN production ok
mksite stale     ohio  $SHA 99999 production ok
mksite oldsha    ohio  0000000000000000000000000000000000000000 $RUN production ok
mksite wrongst   texas $SHA $RUN production ok
mksite nomarker  ohio  $SHA $RUN production nomarker
mksite norobots  ohio  $SHA $RUN production norobots
mksite blockrob  ohio  $SHA $RUN production blockrobots
mksite badcanon  ohio  $SHA $RUN production badcanon
mksite noga      ohio  $SHA $RUN production noga
mksite mixedmap  ohio  $SHA $RUN production mixedmap
mksite multimap  ohio  $SHA $RUN production multimap
mksite onebot    ohio  $SHA $RUN production onebot
mksite pilotidx  ohio  $SHA $RUN pilot ok; echo '<html><head></head></html>' > "$W/pilotidx/index.html"
mksite pilot     ohio  $SHA $RUN pilot ok
mksite pilotprod ohio  $SHA $RUN pilot ok; mksite pilotprod ohio $SHA $RUN production ok  # production build on pilot env marker mismatch below
(cd "$W" && exec python3 -m http.server "$PORT" --bind 127.0.0.1 >/dev/null 2>&1) & SRV=$!
for i in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$PORT/" && break; sleep 0.1; done

verify() { # verify <pass|fail> <desc> <site> <env> [registry] [custom-site]
  local want="$1" desc="$2" site="$3" e="$4" reg="${5:-$REG}" custom="${6:-}"
  local extra=(); [ -n "$custom" ] && extra=(CUSTOM_URL="http://127.0.0.1:$PORT/$custom")
  if env -i PATH="$PATH" STATE=ohio ENV="$e" EXPECT_SHA=$SHA EXPECT_RUN=$RUN GA_ID=G-44PZCDXHG4 REGISTRY="$reg" \
       MARKER_TRIES=1 MARKER_WAIT=0 CONFIRM_PASSES=2 CONFIRM_WAIT=0 WORKERS_DEV_URL="http://127.0.0.1:$PORT/$site" "${extra[@]}" bash "$V" >/dev/null 2>&1; then got=pass; else got=fail; fi
  [ "$got" = "$want" ] && ok || bad "verify: $desc (wanted $want, got $got)"
}
verify pass "current production build"           good production
verify fail "previous run (stale Worker)"        stale production
verify fail "different commit"                   oldsha production
verify fail "wrong state's build"                wrongst production
verify fail "no marker (e.g. Vercel response)"   nomarker production
verify fail "missing robots.txt"                 norobots production
verify fail "robots disallow-all in production"  blockrob production
verify fail "canonical on wrong host"            badcanon production
verify fail "GA missing"                         noga production
verify fail "sitemap lists a longer/mixed host"  mixedmap production
verify fail "multi-line sitemap with another host" multimap production
verify pass "robots blocks one bot only (not sitewide)" onebot production
verify fail "pilot home without noindex"         pilotidx pilot
verify pass "pilot build"                        pilot pilot
verify fail "production build verified as pilot" good pilot
verify fail "pilot verified as production"       pilot production

# per-state custom-domain verification (M1): only states in phase "cloudflare"
CFREG="$W/states-cf.json"; jq '.states.ohio.phase="cloudflare"' "$REG" > "$CFREG"
verify pass "phase cloudflare: worker + custom domain both current" good production "$CFREG" good
verify fail "phase cloudflare: custom domain still stale (Vercel)"  good production "$CFREG" nomarker
verify pass "phase vercel: custom domain not probed"                good production "$REG" nomarker

echo "cf scripts: $pass passed, $failn failed"
[ "$failn" = 0 ]
