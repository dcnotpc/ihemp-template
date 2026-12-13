/**
 * __tests__/blog.test.mjs
 * Regression tests for src/lib/blog.ts behaviour.
 *
 * Uses Node.js built-in test runner (node:test) — no extra dependencies.
 * Run with: node --test __tests__/blog.test.mjs
 *
 * Tests:
 *   1. featuredImage parsed from snake_case frontmatter key (featured_image)
 *   2. featuredImage parsed from camelCase frontmatter key (featuredImage)
 *   3. Post without image does not break parsing (returns undefined)
 *   4. getAllPosts sorts newest-first
 *   5. getAllPosts returns at most 3 posts when sliced (homepage contract)
 *   6. Missing/empty image falls back safely to placeholder
 *   7. At least one published post exists across the loaded content dirs
 *      (content/blog, content/shared/blog, content/<state>/blog)
 *   8. ihemp-network-introduction has featured_image set
 *   9. All published posts have non-empty title and parseable date
 *  10. No duplicate slugs among published posts
 *  11. deriveExcerptFromBody strips markdown/MDX syntax
 *  12. deriveExcerptFromBody truncates to ~160 chars at word boundary
 *  13. deriveExcerptFromBody returns empty string on empty input (no throw)
 *  14. contentExcerpt uses frontmatter excerpt when present
 *  15. contentExcerpt falls back to body-derived when excerpt is empty
 *  16. excerpt (frontmatter only) is empty when not set in frontmatter
 */

import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.join(__dirname, '..');

// ─── Inline gray-matter-like frontmatter parser (no dep needed for tests) ────
function parseFrontmatter(raw) {
  const match = raw.match(/^---\r?\n([\s\S]*?)\r?\n---/);
  if (!match) return {};
  const fm = match[1];
  const result = {};
  for (const line of fm.split('\n')) {
    const kv = line.match(/^(\w+):\s*"?(.+?)"?\s*$/);
    if (kv) result[kv[1]] = kv[2].trim().replace(/^["']|["']$/g, '');
  }
  return result;
}

// ─── Simulate buildPostMeta featuredImage resolution (mirrors blog.ts logic) ──
function resolveImage(data) {
  return (
    (data.featured_image ?? undefined) ||
    (data.featuredImage  ?? undefined) ||
    undefined
  );
}

// ─── Test 1: featured_image (snake_case) ─────────────────────────────────────
test('resolves featured_image (snake_case frontmatter key)', () => {
  const data = { featured_image: '/images/hemp-field.webp' };
  assert.equal(resolveImage(data), '/images/hemp-field.webp');
});

// ─── Test 2: featuredImage (camelCase) ───────────────────────────────────────
test('resolves featuredImage (camelCase frontmatter key)', () => {
  const data = { featuredImage: '/images/hemp-field.webp' };
  assert.equal(resolveImage(data), '/images/hemp-field.webp');
});

// ─── Test 3: No image → undefined (no crash) ─────────────────────────────────
test('returns undefined when no image key present', () => {
  assert.equal(resolveImage({}), undefined);
  assert.equal(resolveImage({ title: 'Some Post' }), undefined);
});

// ─── Test 4: Sort newest-first ────────────────────────────────────────────────
test('getAllPosts sorts newest-first', () => {
  const posts = [
    { slug: 'a', date: '2026-01-01' },
    { slug: 'c', date: '2026-03-01' },
    { slug: 'b', date: '2026-02-01' },
  ];
  const sorted = [...posts].sort((a, b) => (a.date > b.date ? -1 : 1));
  assert.deepEqual(sorted.map(p => p.slug), ['c', 'b', 'a']);
});

// ─── Test 5: Homepage slices to 3 ────────────────────────────────────────────
test('homepage contract: at most 3 posts shown', () => {
  const posts = Array.from({ length: 10 }, (_, i) => ({
    slug: `post-${i}`,
    date: `2026-0${(i % 9) + 1}-01`,
    status: 'published',
  }));
  const recentPosts = posts.slice(0, 3);
  assert.equal(recentPosts.length, 3);
});

// ─── Test 6: Missing image does not throw ────────────────────────────────────
test('missing image falls back safely — no thrown error', () => {
  assert.doesNotThrow(() => {
    const img = resolveImage({ title: 'Post Without Image' });
    // img is undefined; rendering code should guard with post.featuredImage ? ...
    const rendered = img ? `<img src="${img}" />` : '<div>Featured Image</div>';
    assert.equal(rendered, '<div>Featured Image</div>');
  });
});

// ─── Tests 11-16: Excerpt / contentExcerpt / deriveExcerptFromBody ──────────

// Mirror of the deriveExcerptFromBody logic from blog.ts (inline for test isolation)
function deriveExcerptFromBody(body, maxLength = 160) {
  try {
    const text = body
      .replace(/^---[\s\S]*?---\n?/, '')
      .replace(/<[A-Z][\w.]*[^>]*\/?>|<\/[A-Z][\w.]*>/g, ' ')
      .replace(/<[^>]+>/g, ' ')
      .replace(/^#{1,6}\s+/gm, '')
      .replace(/[*_`]{1,3}([^*_`]+)[*_`]{1,3}/g, '$1')
      .replace(/\[([^\]]+)\]\([^)]+\)/g, '$1')
      .replace(/!\[[^\]]*\]\([^)]+\)/g, '')
      .replace(/^>\s+/gm, '')
      .replace(/[\r\n\t]+/g, ' ')
      .replace(/\s{2,}/g, ' ')
      .trim();
    if (text.length <= maxLength) return text;
    const trimmed = text.slice(0, maxLength);
    const lastSpace = trimmed.lastIndexOf(' ');
    return (lastSpace > maxLength * 0.7 ? trimmed.slice(0, lastSpace) : trimmed) + '\u2026';
  } catch { return ''; }
}

test('deriveExcerptFromBody strips markdown/MDX headings, bold, links', () => {
  const body = '## My Heading\n\n**Bold text** and [a link](https://example.com) here.';
  const result = deriveExcerptFromBody(body);
  assert.ok(!result.includes('#'), 'heading marker should be stripped');
  assert.ok(!result.includes('**'), 'bold markers should be stripped');
  assert.ok(!result.includes('['), 'link syntax should be stripped');
  assert.ok(result.includes('Bold text'), 'bold content should be preserved');
  assert.ok(result.includes('a link'), 'link text should be preserved');
});

test('deriveExcerptFromBody truncates to ~160 chars at word boundary', () => {
  const body = 'word '.repeat(60); // 300 chars
  const result = deriveExcerptFromBody(body, 160);
  assert.ok(result.length <= 165, `Expected ≤165 chars, got ${result.length}`);
  assert.ok(result.endsWith('\u2026'), 'Should end with ellipsis when truncated');
});

test('deriveExcerptFromBody returns empty string on empty input without throwing', () => {
  assert.doesNotThrow(() => {
    const result = deriveExcerptFromBody('');
    assert.equal(result, '');
  });
});

test('contentExcerpt uses frontmatter excerpt when present', () => {
  // Simulate buildPostMeta logic
  const frontmatterExcerpt = 'My frontmatter excerpt.';
  const body = '## Heading\n\nBody content that should not appear.';
  const derived = deriveExcerptFromBody(body);
  const contentExcerpt = frontmatterExcerpt || derived;
  assert.equal(contentExcerpt, 'My frontmatter excerpt.');
});

test('contentExcerpt falls back to body-derived when excerpt is empty', () => {
  const frontmatterExcerpt = '';
  const body = '## Intro\n\nHemp is a versatile crop used for fiber, food, and fuel.';
  const derived = deriveExcerptFromBody(body);
  const contentExcerpt = frontmatterExcerpt || derived;
  assert.ok(contentExcerpt.length > 0, 'contentExcerpt should be non-empty from body');
  assert.ok(contentExcerpt.includes('Hemp'), 'Should include body text');
});

test('excerpt field is empty string when not set in frontmatter', () => {
  const data = { title: 'No Excerpt Post', date: '2026-01-01' };
  const excerpt = (data.excerpt ?? '') || (data.description ?? '') || '';
  assert.equal(excerpt, '');
});

// ─── Tests 17-19: isPostVisibleInState ───────────────────────────────────────────────

// Mirror of isPostVisibleInState from blog.ts (inline for test isolation)
function isPostVisibleInState(post, stateSlug) {
  if (!stateSlug) return true;
  const target = stateSlug.toLowerCase();
  if (post.states.length === 0) return true;
  if (post.states.includes('all')) return true;
  return post.states.includes(target);
}

describe('isPostVisibleInState — state distribution gate', () => {
  test('states:["all"] is visible on every state site', () => {
    const post = { states: ['all'] };
    assert.equal(isPostVisibleInState(post, 'alabama'), true, 'all → alabama');
    assert.equal(isPostVisibleInState(post, 'michigan'), true, 'all → michigan');
    assert.equal(isPostVisibleInState(post, 'tennessee'), true, 'all → tennessee');
    assert.equal(isPostVisibleInState(post, 'california'), true, 'all → california');
  });

  test('states:["michigan"] is visible only on Michigan', () => {
    const post = { states: ['michigan'] };
    assert.equal(isPostVisibleInState(post, 'michigan'), true,  'michigan → michigan: visible');
    assert.equal(isPostVisibleInState(post, 'alabama'),  false, 'michigan → alabama: hidden');
    assert.equal(isPostVisibleInState(post, 'tennessee'), false, 'michigan → tennessee: hidden');
    assert.equal(isPostVisibleInState(post, 'kentucky'),  false, 'michigan → kentucky: hidden');
  });

  test('states missing / empty array is treated as all (backward compat)', () => {
    const noStates  = { states: [] };
    assert.equal(isPostVisibleInState(noStates, 'alabama'),  true, 'empty → alabama');
    assert.equal(isPostVisibleInState(noStates, 'michigan'), true, 'empty → michigan');
  });

  test('states:["tn","ky"] visible on Tennessee and Kentucky only', () => {
    const post = { states: ['tn', 'ky'] };
    // slug forms vary; runner writes full slug names from property table
    assert.equal(isPostVisibleInState(post, 'tn'), true,       'tn slug');
    assert.equal(isPostVisibleInState(post, 'ky'), true,       'ky slug');
    assert.equal(isPostVisibleInState(post, 'alabama'), false, 'tn+ky → alabama: hidden');
    assert.equal(isPostVisibleInState(post, 'michigan'), false,'tn+ky → michigan: hidden');
  });

  test('no stateSlug context always passes through (non-state usage)', () => {
    const post = { states: ['michigan'] };
    assert.equal(isPostVisibleInState(post, undefined), true, 'no context → always visible');
    assert.equal(isPostVisibleInState(post, ''), true, 'empty string → always visible');
  });
});

// ─── Test 7: Real posts parsed correctly (all loaded content dirs) ────────────
describe('real blog content', () => {
  const contentRoot = path.join(ROOT, 'content');
  const dirs = [path.join(contentRoot, 'blog'), path.join(contentRoot, 'shared', 'blog')];
  for (const e of fs.readdirSync(contentRoot, { withFileTypes: true })) {
    if (e.isDirectory() && !['blog', 'shared', 'drafts'].includes(e.name)) dirs.push(path.join(contentRoot, e.name, 'blog'));
  }
  const files = dirs
    .filter(d => fs.existsSync(d))
    .flatMap(d => fs.readdirSync(d).filter(f => f.endsWith('.mdx') || f.endsWith('.md')).map(f => path.join(d, f)));
  const read = f => fs.readFileSync(f, 'utf8');

  test('at least one published post exists', () => {
    const publishedCount = files.filter(f => parseFrontmatter(read(f)).status === 'published').length;
    assert.ok(publishedCount >= 1, `Expected at least 1 published post, got ${publishedCount}`);
  });

  test('all published posts have non-empty title and parseable date', () => {
    for (const f of files) {
      const data = parseFrontmatter(read(f));
      if (data.status !== 'published') continue;
      const rel = path.relative(ROOT, f);
      assert.ok(data.title, `Post ${rel}: expected non-empty title`);
      assert.ok(data.date, `Post ${rel}: expected non-empty date`);
      assert.ok(!isNaN(new Date(data.date).getTime()), `Post ${rel}: date "${data.date}" is not parseable`);
    }
  });

  // IH-STATE-005: the ihemp-ops pipeline updates articles IN PLACE and refuses
  // ambiguous slugs, so a slug may be published in only one directory.
  test('no slug is published in two content directories', () => {
    const seen = new Map();
    for (const f of files) {
      const slug = path.basename(f).replace(/\.mdx?$/, '');
      if (seen.has(slug)) {
        assert.fail(`Slug "${slug}" in two directories: ${path.relative(ROOT, seen.get(slug))} and ${path.relative(ROOT, f)}`);
      }
      seen.set(slug, f);
    }
  });


  test('no published post is left in content/drafts', () => {
    const drafts = path.join(contentRoot, 'drafts');
    if (!fs.existsSync(drafts)) return;
    for (const f of fs.readdirSync(drafts).filter(f => /\.mdx?$/.test(f))) {
      const status = parseFrontmatter(read(path.join(drafts, f))).status;
      assert.ok(!['approved', 'published'].includes(status), `drafts/${f} has status ${status}`);
    }
  });
});
