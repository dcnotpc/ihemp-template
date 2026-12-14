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
  [ "$6" = noxrobots ] || touch "$d/_xrobots"   # local server adds X-Robots-Tag: noindex, like out/_headers on workers.dev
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
mksite noxrob    ohio  $SHA $RUN production noxrobots
mksite pilotnox  ohio  $SHA $RUN pilot noxrobots
mksite custom    ohio  $SHA $RUN production noxrobots   # a custom domain: no X-Robots-Tag
mksite pilotprod ohio  $SHA $RUN pilot ok; mksite pilotprod ohio $SHA $RUN production ok  # production build on pilot env marker mismatch below
cat > "$W/srv.py" <<'PY'
import http.server, os, sys
class H(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        site = self.path.lstrip("/").split("/")[0].split("?")[0]
        if site and os.path.exists(os.path.join(os.getcwd(), site, "_xrobots")): self.send_header("X-Robots-Tag", "noindex")
        super().end_headers()
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
(cd "$W" && exec python3 srv.py "$PORT" >/dev/null 2>&1) & SRV=$!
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
verify fail "workers.dev without X-Robots-Tag (production)" noxrob production
verify fail "workers.dev without X-Robots-Tag (pilot)"      pilotnox pilot

# per-state custom-domain verification (M1): only states in phase "cloudflare"
CFREG="$W/states-cf.json"; jq '.states.ohio.phase="cloudflare"' "$REG" > "$CFREG"
verify pass "phase cloudflare: worker + custom domain both current" good production "$CFREG" custom
verify fail "phase cloudflare: custom domain sends X-Robots-Tag noindex" good production "$CFREG" good
verify fail "phase cloudflare: custom domain still stale (Vercel)"  good production "$CFREG" nomarker
verify pass "phase vercel: custom domain not probed"                good production "$REG" nomarker


# ── affected states (Dave 2026-12-14): Vercel skip step + Cloudflare push narrowing ─────────────
A="$ROOT/.github/scripts/affected-states.mjs"; VI="$ROOT/.github/scripts/vercel-ignore.sh"; NW="$ROOT/.github/scripts/cf-narrow.sh"
G="$W/affrepo"; rm -rf "$G"; mkdir -p "$G/.github/scripts" "$G/deploy" "$G/ihemp-template/src" "$G/ihemp-template/content/shared/blog" \
  "$G/ihemp-template/content/ohio/blog" "$G/ihemp-template/content/blog" "$G/ihemp-template/content/drafts"
cp "$A" "$VI" "$NW" "$G/.github/scripts/"; cp "$REG" "$G/deploy/states.json"
post() { printf -- '---\ntitle: "t"\n%s\nstatus: published\n---\nbody %s\n' "$2" "$RANDOM" > "$G/ihemp-template/content/$1"; }
post shared/blog/net.mdx 'states: ["all"]'; post shared/blog/two.mdx 'states: ["ohio", "texas"]'
post blog/legacy.mdx 'states: ohio'; post ohio/blog/o.mdx 'states: ["ohio"]'; echo x > "$G/ihemp-template/src/page.tsx"; echo t > "$G/ihemp-template/content/TAGS.yml"
gq() { git -C "$G" "$@" >/dev/null 2>&1; }
gq init -q -b main; gq -c user.email=t@t -c user.name=t add -A; gq -c user.email=t@t -c user.name=t commit -qm base
BASE0="$(git -C "$G" rev-parse HEAD)"
# aff <want-json> <mode> <description> <change-command...>  (each case starts from BASE0)
aff() {
  local want="$1" mode="$2" desc="$3"; shift 3
  gq checkout -q -f "$BASE0"; ( cd "$G" && eval "$*" ); gq add -A; gq -c user.email=t@t -c user.name=t commit -qm "$desc"
  local got; got="$(cd "$G" && node .github/scripts/affected-states.mjs --base "$BASE0" --head "$(git rev-parse HEAD)" --mode "$mode" | jq -c 'if .all then "ALL" else .states end')"
  [ "$got" = "$want" ] && ok || bad "affected: $desc (wanted $want, got $got)"
  HEADX="$(git -C "$G" rev-parse HEAD)"
}
aff '"ALL"'              vercel     "shared template code"          'echo y >> ihemp-template/src/page.tsx'
aff '"ALL"'              vercel     "tag list"                      'echo u >> ihemp-template/content/TAGS.yml'
aff '["ohio"]'           vercel     "ohio article edit"             'echo more >> ihemp-template/content/ohio/blog/o.mdx'
aff '["michigan"]'       vercel     "new ihempmi.com article"       'mkdir -p ihemp-template/content/michigan/blog; echo hi > ihemp-template/content/michigan/blog/m.mdx'
aff '["ohio"]'           vercel     "ohio article deleted"          'rm ihemp-template/content/ohio/blog/o.mdx'
aff '["ohio","texas"]'   vercel     "shared article for 2 states"   'echo more >> ihemp-template/content/shared/blog/two.mdx'
aff '"ALL"'              vercel     "network article (all)"         'echo more >> ihemp-template/content/shared/blog/net.mdx'
aff '["ohio","texas"]'   vercel     "audience narrowed: old+new"    'sed -i "s/\"ohio\", \"texas\"/\"texas\"/" ihemp-template/content/shared/blog/two.mdx'
aff '["ohio"]'           vercel     "pipeline article, scalar state" 'echo more >> ihemp-template/content/blog/legacy.mdx'
aff '["iowa","kansas"]'  vercel     "new article, block list"       'printf -- "---\ntitle: x\nstates:\n  - iowa\n  - kansas\n---\nb\n" > ihemp-template/content/blog/new.mdx'
aff '"ALL"'              vercel     "new article, no states field"  'printf -- "---\ntitle: x\n---\nb\n" > ihemp-template/content/blog/n2.mdx'
aff '"ALL"'              vercel     "unknown state name"            'printf -- "---\ntitle: x\nstates: [\"atlantis\"]\n---\nb\n" > ihemp-template/content/blog/n3.mdx'
aff '[]'                 vercel     "draft only"                    'echo d > ihemp-template/content/drafts/d.mdx'
aff '[]'                 vercel     "deploy workflow (not Vercel)"  'mkdir -p .github/workflows; echo w > .github/workflows/cf-deploy.yml'
aff '"ALL"'              cloudflare "deploy workflow (Cloudflare)"  'mkdir -p .github/workflows; echo w > .github/workflows/cf-deploy.yml'
aff '"ALL"'              cloudflare "registry change (Cloudflare)"  'echo " " >> deploy/states.json'
aff '[]'                 cloudflare "docs outside the app"          'echo r > README.md'
# Vercel Ignored Build Step: exit 1 = build, 0 = skip
aff '["ohio"]' vercel "ohio change for the skip step" 'echo more >> ihemp-template/content/ohio/blog/o.mdx'
vi() { local want="$1" desc="$2"; shift 2; ( cd "$G/ihemp-template" && env -i PATH="$PATH" "$@" bash ../.github/scripts/vercel-ignore.sh >/dev/null 2>&1 ); local rc=$?
  { [ "$want" = build ] && [ $rc -ne 0 ]; } || { [ "$want" = skip ] && [ $rc -eq 0 ]; } && ok || bad "vercel-ignore: $desc (wanted $want, rc $rc)"; }
vi build "ohio project builds"           NEXT_PUBLIC_STATE=ohio  VERCEL_GIT_PREVIOUS_SHA="$BASE0" VERCEL_GIT_COMMIT_SHA="$HEADX"
vi skip  "texas project skips"           NEXT_PUBLIC_STATE=texas VERCEL_GIT_PREVIOUS_SHA="$BASE0" VERCEL_GIT_COMMIT_SHA="$HEADX"
vi build "no previous deployment"        NEXT_PUBLIC_STATE=texas VERCEL_GIT_COMMIT_SHA="$HEADX"
vi build "[build all] in message"        NEXT_PUBLIC_STATE=texas VERCEL_GIT_PREVIOUS_SHA="$BASE0" VERCEL_GIT_COMMIT_SHA="$HEADX" VERCEL_GIT_COMMIT_MESSAGE="fix [build all]"
vi build "unknown previous commit"       VERCEL_IGNORE_REMOTE=/nonexistent NEXT_PUBLIC_STATE=texas VERCEL_GIT_PREVIOUS_SHA=1234567890123456789012345678901234567890 VERCEL_GIT_COMMIT_SHA="$HEADX"
aff '"ALL"' vercel "template change for the skip step" 'echo y >> ihemp-template/src/page.tsx'
vi build "template change builds texas"  NEXT_PUBLIC_STATE=texas VERCEL_GIT_PREVIOUS_SHA="$BASE0" VERCEL_GIT_COMMIT_SHA="$HEADX"
# Cloudflare push narrowing against each site's live build marker
aff '["ohio"]' cloudflare "ohio change for narrowing" 'echo more >> ihemp-template/content/ohio/blog/o.mdx'
MK="$W/markers"; mkdir -p "$MK"
mk() { jq -n --arg s "$1" --arg sha "$2" --arg e "$3" '{state:$s,sha:$sha,run:"1",env:$e}' > "$MK/$1.json"; }
narrow() { local want="$1" desc="$2" msg="${3:-}"; local o; o="$(mktemp)"
  ( cd "$G" && env -i PATH="$PATH" STATES='["ohio","texas","iowa"]' REGISTRY=deploy/states.json HEAD_SHA="$HEADX" COMMIT_MSG="$msg" MARKER_DIR="$MK" OUT="$o" bash .github/scripts/cf-narrow.sh >/dev/null 2>&1 )
  local got; got="$(sed -n 's/^states=//p' "$o")"; rm -f "$o"; [ "$got" = "$want" ] && ok || bad "cf-narrow: $desc (wanted $want, got $got)"; }
rm -f "$MK"/*; mk ohio "$BASE0" production; mk texas "$BASE0" production; mk iowa "$BASE0" production
narrow '["ohio"]'               "live at base: only the affected state deploys"
narrow '["ohio","texas","iowa"]' "[build all] keeps every state" "x [build all]"
mk texas "$HEADX" production;    narrow '["ohio"]' "state already live at this commit is skipped"
mk texas "$BASE0" pilot;         narrow '["ohio","texas"]' "pilot marker on a production site keeps the state"
rm -f "$MK/texas.json";          narrow '["ohio","texas"]' "no marker keeps the state"
mk texas 1234567890123456789012345678901234567890 production; narrow '["ohio","texas"]' "unknown live commit keeps the state"
mk texas "$BASE0" production; mk iowa "$BASE0" production
aff '"ALL"' cloudflare "template change for narrowing" 'echo y >> ihemp-template/src/page.tsx'
narrow '["ohio","texas","iowa"]' "template change keeps every cut-over state"

echo "cf scripts: $pass passed, $failn failed"
[ "$failn" = 0 ]
