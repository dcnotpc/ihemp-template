/**
 * Sitemap — Phase 1.5.2
 *
 * Only published posts are included in the sitemap, in all environments.
 * This is intentional: even on a preview deployment, we never want draft
 * URLs surfaced to search engines via the sitemap.
 */

import type { MetadataRoute } from "next";
import { getAllPosts } from "@/lib/blog";
import { stateConfig } from "@/config/state";

// Static export (Cloudflare Pages): must be explicitly static, generated at build time
export const dynamic = "force-static";

export default function sitemap(): MetadataRoute.Sitemap {
  const baseUrl = `https://${stateConfig.domain}`;

  // Always production-only — never include unpublished posts in the sitemap,
  // in any environment (explicit filter: preview builds must not leak drafts).
  const publishedPosts = getAllPosts({
    stateSlug: stateConfig.slug,
    includeUnpublished: true,
  }).filter((p) => p.status === "published");

  const postEntries: MetadataRoute.Sitemap = publishedPosts.map((post) => ({
    url: `${baseUrl}/blog/${post.slug}`,
    lastModified: post.date ? new Date(post.date) : new Date(),
    changeFrequency: "monthly",
    priority: 0.7,
  }));

  return [
    {
      url: baseUrl,
      lastModified: new Date(),
      changeFrequency: "weekly",
      priority: 1,
    },
    {
      url: `${baseUrl}/blog`,
      lastModified: new Date(),
      changeFrequency: "weekly",
      priority: 0.8,
    },
    ...postEntries,
  ];
}
