import type { ImgHTMLAttributes } from "react";

type Props = ImgHTMLAttributes<HTMLImageElement> & {
  /** Eager-load (above-the-fold). Default: lazy. */
  priority?: boolean;
  /** Absolute-fill inside a sized relative parent (replaces next/image `fill`). */
  fill?: boolean;
};

/**
 * Drop-in replacement for next/image for static export (Cloudflare Pages).
 * Static exports have no server-side image optimizer, so pre-optimized
 * source images (WebP) are served directly at their natural size.
 * width/height attributes (when provided) reserve space and prevent CLS.
 */
export default function StaticImage({ priority, fill, className, ...rest }: Props) {
  return (
    <img
      loading={priority ? "eager" : "lazy"}
      decoding="async"
      className={[fill ? "absolute inset-0 w-full h-full" : "", className || ""].join(" ").trim()}
      {...rest}
    />
  );
}
