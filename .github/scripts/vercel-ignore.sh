#!/usr/bin/env bash
# Vercel "Ignored Build Step" for the 17 ihemp-<state> projects (prepared 2026-12-14, NOT yet applied).
# Project setting (Dave approves before it is set): Settings -> Git -> Ignored Build Step -> Custom:
#     bash ../.github/scripts/vercel-ignore.sh
# (the projects' root directory is ihemp-template/). Vercel semantics: exit 0 = SKIP, exit 1 = BUILD.
# Fails safe: anything unexpected builds.
set -u
STATE="$(printf '%s' "${NEXT_PUBLIC_STATE:-colorado}" | tr 'A-Z' 'a-z')"   # app default is colorado (src/config/state.ts)
PREV="${VERCEL_GIT_PREVIOUS_SHA:-}"   # last successful deployment of this project on this branch
HEAD_SHA="${VERCEL_GIT_COMMIT_SHA:-$(git rev-parse HEAD 2>/dev/null)}"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

build() { echo "vercel-ignore: BUILD ${STATE}: $*"; exit 1; }
skip()  { echo "vercel-ignore: SKIP ${STATE}: $*"; exit 0; }

case "${VERCEL_GIT_COMMIT_MESSAGE:-}" in *"[build all]"*) build "commit message asks for [build all]";; esac
[ -n "$PREV" ] || build "no previous deployment to compare with"
[ -n "$HEAD_SHA" ] || build "no commit SHA"
command -v node >/dev/null 2>&1 || build "node not available"
# Vercel clones shallowly; fetch the previous deployment's commit if it is missing (public repo).
if ! git cat-file -e "${PREV}^{commit}" 2>/dev/null; then
  git fetch --quiet --depth=1 "${VERCEL_IGNORE_REMOTE:-https://github.com/dcnotpc/ihemp-template.git}" "$PREV" 2>/dev/null \
    || build "previous commit ${PREV:0:7} not available"
fi
res="$(node "$DIR/affected-states.mjs" --base "$PREV" --head "$HEAD_SHA" --mode vercel 2>/dev/null)" || build "change analysis failed"
echo "vercel-ignore: ${PREV:0:7}..${HEAD_SHA:0:7} -> $res"
node -e 'const r=JSON.parse(process.argv[1]); process.exit(r.all || r.states.includes(process.argv[2]) ? 1 : 0)' "$res" "$STATE" \
  && skip "no change for this state since ${PREV:0:7}" || build "change affects this state"
