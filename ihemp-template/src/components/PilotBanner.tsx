import { stateConfig } from "@/config/state";
import { isPreviewBuild } from "@/lib/seo";

/**
 * Preview-only banner.
 *
 * Rendered ONLY when NEXT_PUBLIC_PREVIEW=1 (workers.dev pilot / staging).
 * It makes a pilot deployment visually distinct from the production site
 * and shows the build tag (NEXT_PUBLIC_BUILD_TAG, stamped at build time)
 * so that a given deployment — and a rollback to an earlier version —
 * can be identified from the served HTML alone.
 *
 * Production builds (NEXT_PUBLIC_PREVIEW unset) render nothing and are
 * byte-for-byte unaffected.
 */
export default function PilotBanner() {
  if (!isPreviewBuild()) return null;
  const tag = process.env.NEXT_PUBLIC_BUILD_TAG ?? "local";
  return (
    <div
      role="note"
      className="w-full bg-amber-800 text-amber-50 text-center text-xs sm:text-sm px-4 py-1.5 font-medium"
    >
      Cloudflare pilot preview — {stateConfig.siteName} — build {tag} (not the
      production site)
    </div>
  );
}
