/**
 * SEO helpers — canonical URLs, Open Graph, Twitter, robots.
 *
 * Build-time flags:
 *   NEXT_PUBLIC_PREVIEW=1  → noindex on all pages + robots.txt disallow-all.
 *                            Set for preview/edge environments (workers.dev
 *                            pilot, staging). Production builds must NOT set it.
 *   NEXT_PUBLIC_CANONICAL_HOST  → overrides stateConfig.domain for canonical
 *                            URLs (used when a preview is served on a
 *                            different host but should still point canonicals
 *                            at production). Default: production domain.
 */

import type { Metadata } from "next";
import { stateConfig } from "@/config/state";

/** True when this build targets a preview/edge environment. */
export function isPreviewBuild(): boolean {
  return process.env.NEXT_PUBLIC_PREVIEW === "1";
}

/**
 * Canonical host. Canonical URLs should point at the production domain even
 * when the build is served from a preview host — except in preview builds,
 * where noindex suppresses them anyway (we then omit canonical entirely to
 * avoid any confusion).
 */
export function canonicalHost(): string {
  if (process.env.NEXT_PUBLIC_CANONICAL_HOST) {
    return process.env.NEXT_PUBLIC_CANONICAL_HOST.replace(/^https?:\/\//, "");
  }
  return stateConfig.domain;
}

/** Absolute production URL for a site-relative path ("/blog/foo"). */
export function absoluteUrl(path = "/"): string {
  return `https://${canonicalHost()}${path === "/" ? "" : path}`;
}

/** Per-page metadata block: canonical, Open Graph, Twitter. */
export function pageMetadata(opts: {
  path: string;
  title: string;
  description?: string;
  type?: "website" | "article";
  image?: string;
  publishedTime?: string;
  modifiedTime?: string;
}): Metadata {
  const { path, title, type = "website" } = opts;
  const description = opts.description ?? stateConfig.description;

  const ogImage = opts.image
    ? opts.image.startsWith("http")
      ? opts.image
      : absoluteUrl(opts.image)
    : undefined;

  const og: Record<string, unknown> = {
    title,
    description,
    url: absoluteUrl(path),
    type,
    siteName: stateConfig.siteName,
    locale: "en_US",
  };
  if (ogImage) og.images = ogImage;
  // Next.js renders article fields at the OpenGraph top level (type: "article"),
  // not under an `article` key.
  if (type === "article") {
    if (opts.publishedTime) og.publishedTime = opts.publishedTime;
    if (opts.modifiedTime) og.modifiedTime = opts.modifiedTime;
  }

  const twitter: Record<string, unknown> = {
    card: "summary",
    title,
    description,
  };
  if (ogImage) twitter.images = ogImage;

  // Preview builds: suppress indexing everywhere.
  const robots = isPreviewBuild()
    ? {
        index: false,
        follow: false,
        googleBot: { index: false, follow: false },
      }
    : undefined;

  return {
    title,
    description,
    ...(isPreviewBuild() ? {} : { alternates: { canonical: path } }),
    openGraph: og,
    twitter,
    ...(robots ? { robots } : {}),
  };
}
