/**
 * robots.txt — generated at build time (static export → robots.txt file).
 *
 * Preview builds (NEXT_PUBLIC_PREVIEW=1): disallow everything so no
 * preview/edge environment is ever indexed.
 * Production: allow everything + sitemap location.
 */

import type { MetadataRoute } from "next";
import { absoluteUrl, isPreviewBuild } from "@/lib/seo";

// Static export: generate at build time
export const dynamic = "force-static";

export default function robots(): MetadataRoute.Robots {
  if (isPreviewBuild()) {
    return {
      rules: [
        {
          userAgent: "*",
          disallow: "/",
        },
      ],
    };
  }

  return {
    rules: [
      {
        userAgent: "*",
        allow: "/",
      },
    ],
    sitemap: `${absoluteUrl()}/sitemap.xml`,
  };
}
