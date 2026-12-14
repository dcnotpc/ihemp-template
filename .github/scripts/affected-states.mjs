#!/usr/bin/env node
// Which state sites does the change BASE..HEAD affect? (Dave 2026-12-14: rebuild only what changed.)
//
// Used by the Vercel "Ignored Build Step" (vercel-ignore.sh) and by cf-deploy. Rules, conservative
// by design (anything not understood rebuilds every state):
//   ihemp-template/content/<state>/blog/*        -> that state
//   ihemp-template/content/{blog,shared/blog}/*  -> the post's audience before AND after the change
//                                                  (`states:`/`state:`; missing, empty or "all" = every state)
//   ihemp-template/content/drafts/**             -> none (never built)
//   any other ihemp-template/** path             -> every state (template, styles, config, TAGS.yml, images)
//   outside ihemp-template/                      -> none for Vercel; for Cloudflare, the deploy workflow,
//                                                  its cf-*.sh scripts and deploy/states.json -> every state
// Usage: node affected-states.mjs --base SHA --head SHA [--mode vercel|cloudflare] [--registry deploy/states.json]
// Prints JSON {all, states, reasons}. Any git error -> {all: true}.
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const args = Object.fromEntries(process.argv.slice(2).reduce((acc, a, i, arr) => {
  if (a.startsWith("--")) acc.push([a.slice(2), arr[i + 1]]);
  return acc;
}, []));
const mode = args.mode ?? "vercel";
const here = path.dirname(new URL(import.meta.url).pathname);
const registryPath = args.registry ?? path.join(here, "..", "..", "deploy", "states.json");
const KNOWN = Object.keys(JSON.parse(fs.readFileSync(registryPath, "utf8")).states);
const APP = "ihemp-template/";
const SHA = /^[0-9a-f]{7,40}$/;

const git = (...a) => execFileSync("git", a, { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"], maxBuffer: 64 << 20 });
const out = (o) => { process.stdout.write(JSON.stringify(o) + "\n"); process.exit(0); };
const everything = (reason) => out({ all: true, states: [...KNOWN], reasons: [reason] });

/** Audience of a post: a Set of states, or "all". Unreadable -> "all". */
export function audience(text) {
  const m = /^---\r?\n([\s\S]*?)\r?\n---/.exec(String(text ?? ""));
  if (!m) return "all";
  const lines = m[1].split(/\r?\n/);
  const i = lines.findIndex((l) => /^states?\s*:/.test(l));
  if (i < 0) return "all"; // missing states = visible everywhere (blog.ts)
  let rest = lines[i].replace(/^states?\s*:\s*/, "").trim();
  let items;
  if (rest.startsWith("[")) {
    if (!rest.endsWith("]")) return "all";
    items = rest.slice(1, -1).split(",");
  } else if (rest === "") {
    items = [];
    for (let j = i + 1; j < lines.length && /^\s+-\s*/.test(lines[j]); j++) items.push(lines[j].replace(/^\s+-\s*/, ""));
  } else items = [rest];
  items = items.map((x) => x.trim().replace(/^["']|["']$/g, "").toLowerCase()).filter(Boolean);
  if (items.length === 0 || items.includes("all")) return "all";
  if (items.some((x) => !KNOWN.includes(x))) return "all"; // unknown name: be safe
  return new Set(items);
}

function main() {
  const { base, head } = args;
  if (!SHA.test(base ?? "") || /^0+$/.test(base)) everything("no usable base commit");
  if (!SHA.test(head ?? "")) everything("no usable head commit");
  let changes;
  try {
    git("cat-file", "-e", `${base}^{commit}`);
    changes = git("diff", "--name-status", "--no-renames", base, head).split("\n").filter(Boolean).map((l) => l.split("\t"));
  } catch {
    everything(`cannot diff ${base.slice(0, 7)}..${head.slice(0, 7)}`);
  }
  const states = new Set();
  const reasons = [];
  const show = (sha, p) => { try { return git("show", `${sha}:${p}`); } catch { return null; } };
  for (const [status, p] of changes) {
    if (!p.startsWith(APP)) {
      if (mode === "cloudflare" && (p === ".github/workflows/cf-deploy.yml" || /^\.github\/scripts\/(cf-[^/]+\.sh|affected-states\.mjs)$/.test(p) || p === "deploy/states.json")) {
        everything(`deploy configuration changed: ${p}`);
      }
      continue;
    }
    const rel = p.slice(APP.length);
    if (rel.startsWith("content/drafts/")) continue;
    let m = /^content\/([a-z]+)\/blog\/[^/]+$/.exec(rel);
    if (m && m[1] !== "shared" && KNOWN.includes(m[1])) { states.add(m[1]); reasons.push(`${m[1]}: ${rel}`); continue; }
    m = /^content\/(?:blog|shared\/blog)\/[^/]+\.mdx?$/.exec(rel);
    if (m) {
      const before = status === "A" ? null : audience(show(base, p));
      const after = status === "D" ? null : audience(show(head, p));
      for (const a of [before, after]) {
        if (a === null) continue;
        if (a === "all") everything(`network post changed: ${rel}`);
        for (const s of a) states.add(s);
      }
      reasons.push(`${[...new Set([...(before ?? []), ...(after ?? [])])].join(",")}: ${rel}`);
      continue;
    }
    everything(`shared template file changed: ${rel}`);
  }
  out({ all: false, states: [...states].sort(), reasons });
}

if (import.meta.url === `file://${process.argv[1]}`) main();
