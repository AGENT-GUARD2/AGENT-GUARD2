import { lazy, Suspense, useEffect, useId, useState } from "react";
import type { MaskFn } from "metal-fx";
import { usePrefersReducedMotion } from "./dotmatrix-hooks";

const MetalFx = lazy(() =>
  import("metal-fx").then((module) => ({ default: module.MetalFx })),
);
const outline =
  "M32 4C35 23 41 29 60 32C41 35 35 41 32 60C29 41 23 35 4 32C23 29 29 23 32 4Z";

const paintStar: MaskFn = (context, width, height) => {
  context.save();
  context.scale(width / 64, height / 64);
  context.strokeStyle = "#fff";
  context.lineWidth = 4;
  context.lineJoin = "round";
  context.stroke(new Path2D(outline));
  context.restore();
};

export default function MetalStar({
  className = "",
  static: staticMark = false,
  paused = false,
}: {
  className?: string;
  static?: boolean;
  paused?: boolean;
}) {
  const gradient = useId();
  const reducedMotion = usePrefersReducedMotion();
  const [visible, setVisible] = useState(
    () => document.visibilityState !== "hidden",
  );
  useEffect(() => {
    const update = () => setVisible(document.visibilityState !== "hidden");
    document.addEventListener("visibilitychange", update);
    return () => document.removeEventListener("visibilitychange", update);
  }, []);
  return (
    <span className={`metal-star ${className}`} aria-hidden="true">
      <svg className="metal-star-outline" viewBox="0 0 64 64">
        <defs>
          <linearGradient
            id={gradient}
            x1="0"
            y1="0"
            x2="1"
            y2="1"
            gradientUnits="objectBoundingBox"
          >
            <stop offset="0" stopColor="#fbfdff" />
            <stop offset=".28" stopColor="#747c89" />
            <stop offset=".48" stopColor="#e4e9f1" />
            <stop offset=".72" stopColor="#69717e" />
            <stop offset="1" stopColor="#f3f5fa" />
          </linearGradient>
        </defs>
        <path
          d={outline}
          fill="none"
          stroke={`url(#${gradient})`}
          strokeWidth="4"
          strokeLinejoin="round"
        />
      </svg>
      {!staticMark && (
        <Suspense fallback={null}>
          <MetalFx
            className="metal-star-effect"
            preset="silver"
            theme="auto"
            mask={paintStar}
            disableGlow
            glowGain={0}
            glowMode="ring"
            normalizeHostStyles={false}
            paused={paused || reducedMotion || !visible}
            style={{ background: "transparent", boxShadow: "none" }}
          >
            <span className="metal-star-size" />
          </MetalFx>
        </Suspense>
      )}
    </span>
  );
}
