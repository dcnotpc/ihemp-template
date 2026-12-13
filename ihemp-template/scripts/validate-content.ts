#!/usr/bin/env tsx
/**
 * iHemp Content Validator — Standalone Script
 *
 * Two validation layers per post:
 *   1. Frontmatter — validateFrontmatter() (sync): required fields, types, tags, status rules
 *   2. MDX compilation — validateMdxCompile() (async): full @mdx-js/mdx compile
 *      Catches HTML comments, bad JSX, invalid syntax — anything that would fail
 *      a Next.js build but pass a frontmatter-only check.
 *
 * A green checkmark from this script means: "this will build."
 *
 * Usage:
 *   npm run validate
 *
 * Exit codes:
 *   0 — all posts valid
 *   1 — one or more posts failed validation
 */

import fs from "fs";
import path from "path";
import matter from "gray-matter";
import { validateFrontmatter, validateMdxCompile } from "../src/lib/content-validator";

// ─── Config ──────────────────────────────────────────────────────────────────

// Every directory the site loads posts from (see src/lib/blog.ts):
//   content/blog/ (ihemp-ops pipeline), content/shared/blog/, content/<state>/blog/
// content/drafts/ is staging and never loaded, so it is not validated here.
function contentDirs(): string[] {
  const root = path.resolve(process.cwd(), "content");
  const dirs = [path.join(root, "blog"), path.join(root, "shared", "blog")];
  if (fs.existsSync(root)) {
    for (const entry of fs.readdirSync(root, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name))) {
      if (!entry.isDirectory() || ["blog", "shared", "drafts"].includes(entry.name)) continue;
      dirs.push(path.join(root, entry.name, "blog"));
    }
  }
  return dirs.filter((d) => fs.existsSync(d));
}
const CONTENT_DIRS = contentDirs();

const SUPPORTED_EXTENSIONS = [".md", ".mdx"];

// ─── Runner ──────────────────────────────────────────────────────────────────

type ValidationFailure = {
  file: string;
  errors: string[];
};

async function scanDir(dir: string): Promise<ValidationFailure[]> {
  if (!fs.existsSync(dir)) {
    console.warn(`[validate] Directory not found — skipping: ${dir}`);
    return [];
  }

  const files = fs.readdirSync(dir).filter((f) =>
    SUPPORTED_EXTENSIONS.some((ext) => f.endsWith(ext))
  );

  const failures: ValidationFailure[] = [];

  for (const filename of files) {
    const filePath = path.join(dir, filename);
    const raw = fs.readFileSync(filePath, "utf8");
    const { data, content: body } = matter(raw);
    const fileErrors: string[] = [];

    // Layer 1: frontmatter + static body checks (sync)
    const fmResult = validateFrontmatter(data, filePath, body);
    fileErrors.push(...fmResult.errors);

    // Layer 2: MDX compilation (async) — only run if frontmatter passed
    // Rationale: no point compiling MDX when the frontmatter is already broken;
    // fix frontmatter first so compile errors are unambiguous.
    if (fmResult.valid) {
      const mdxResult = await validateMdxCompile(body, filePath);
      fileErrors.push(...mdxResult.errors);
    }

    if (fileErrors.length > 0) {
      failures.push({ file: filePath, errors: fileErrors });
    }
  }

  return failures;
}

async function run(): Promise<void> {
  console.log("🌿 iHemp Content Validator\n");

  let totalFiles = 0;
  let totalFailures = 0;
  const allFailures: ValidationFailure[] = [];

  for (const dir of CONTENT_DIRS) {
    const dirFiles = fs.existsSync(dir)
      ? fs.readdirSync(dir).filter((f) =>
          SUPPORTED_EXTENSIONS.some((ext) => f.endsWith(ext))
        ).length
      : 0;

    totalFiles += dirFiles;
    const failures = await scanDir(dir);
    allFailures.push(...failures);
    totalFailures += failures.length;
  }

  // IH-STATE-005: a slug must be published in exactly one directory. The site's
  // precedence (shared < state < content/blog) is only a defensive fallback; the
  // publishing pipeline refuses ambiguous slugs, so CI refuses them too.
  const slugDirs = new Map<string, string[]>();
  for (const dir of CONTENT_DIRS) {
    for (const f of fs.readdirSync(dir)) {
      const ext = SUPPORTED_EXTENSIONS.find((e) => f.endsWith(e));
      if (!ext) continue;
      const slug = f.slice(0, -ext.length);
      slugDirs.set(slug, [...(slugDirs.get(slug) ?? []), path.join(dir, f)]);
    }
  }
  for (const [slug, files] of slugDirs) {
    if (files.length > 1) {
      allFailures.push({ file: files[0], errors: [`Ambiguous slug "${slug}": published in ${files.length} directories (${files.map((f) => path.relative(process.cwd(), f)).join(", ")}). Keep exactly one.`] });
      totalFailures++;
    }
  }

  if (totalFiles === 0) {
    console.error("❌ No posts found in any content directory — refusing a vacuous pass.\n");
    process.exit(1);
  }

  if (allFailures.length === 0) {
    console.log(`✅ All ${totalFiles} post(s) passed validation (frontmatter + MDX compilation).\n`);
    process.exit(0);
  }

  console.error(`❌ Validation failed — ${totalFailures} of ${totalFiles} post(s) have errors:\n`);

  for (const failure of allFailures) {
    const relPath = path.relative(process.cwd(), failure.file);
    console.error(`  📄 ${relPath}`);
    for (const err of failure.errors) {
      console.error(`     • ${err}`);
    }
    console.error("");
  }

  console.error(
    "Fix the errors above before merging. Run `npm run validate` locally to re-check.\n"
  );

  process.exit(1);
}

run();
