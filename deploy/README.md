# Deployment registry and build skipping

- `states.json`: one entry per state site (domain, Cloudflare Worker, hosting phase, production eligibility).
  Read by `.github/scripts/cf-resolve.sh`, `cf-verify.sh`, `cf-narrow.sh` and `affected-states.mjs`.
- Which sites a change affects: `.github/scripts/affected-states.mjs` (template/config -> all 17; a state's
  article -> that state; a shared article -> its `states:` audience; drafts -> none; unknown -> all).
- Vercel (17 `ihemp-<state>` projects, Ignored Build Step set 2026-12-14):
  `f="$(git rev-parse --show-toplevel)/.github/scripts/vercel-ignore.sh"; [ -f "$f" ] && bash "$f" || exit 1`
  Only an explicit "not affected" skips; a missing script or any error builds. `[build all]` in a commit
  message builds every site. Rollback: clear the Ignored Build Step on the projects (previous value: none).
- Cloudflare: a push to main deploys only affected cut-over states (`cf-narrow.sh`).
