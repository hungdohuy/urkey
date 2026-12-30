/**
 * The highlight that slides to the chosen row or tab (design-principles §3.8). Put it first in a positioned container and mark
 * the chosen child with `data-glide`; the highlight measures that child and moves there from where it is now, so a quick second
 * choice never jumps. It is decoration: the chosen child still says so itself (`aria-current`, `aria-selected`, its colour).
 */
import { useCallback, useEffect, useLayoutEffect, useRef } from "react";
import s from "./ui.module.css";

export function Glide({ as: Tag = "span", className }: { /** A list allows only `li` children. */ as?: "span" | "li"; className?: string | undefined }) {
  const ref = useRef<HTMLElement | null>(null);
  const place = useCallback(() => {
    const el = ref.current;
    const target = el?.parentElement?.querySelector<HTMLElement>("[data-glide]");
    if (el === null) return;
    if (target === null || target === undefined) {
      el.style.opacity = "0";
      return;
    }
    // Appears in place; it only slides from one choice to the next.
    const appearing = el.style.opacity !== "1";
    if (appearing) el.style.transition = "none";
    el.style.transform = `translate(${String(target.offsetLeft)}px, ${String(target.offsetTop)}px)`;
    el.style.width = `${String(target.offsetWidth)}px`;
    el.style.height = `${String(target.offsetHeight)}px`;
    el.style.opacity = "1";
    if (appearing) {
      el.getBoundingClientRect(); // apply the position before the transition is back
      el.style.transition = "";
    }
  }, []);
  // After every render: the choice, the order of the rows or their number may have changed.
  useLayoutEffect(place);
  useEffect(() => {
    const parent = ref.current?.parentElement;
    if (parent === null || parent === undefined || typeof ResizeObserver === "undefined") return;
    const o = new ResizeObserver(place);
    o.observe(parent);
    return () => {
      o.disconnect();
    };
  }, [place]);
  return (
    <Tag
      ref={(el: HTMLElement | null) => {
        ref.current = el;
      }}
      className={[s.glide, className].filter(Boolean).join(" ")}
      aria-hidden="true"
      role={Tag === "li" ? "presentation" : undefined}
    />
  );
}
