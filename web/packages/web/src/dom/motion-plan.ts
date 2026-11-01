import { getEngine } from '../core/engine.js';
export interface Settings {
  mass: number;
  stiffness: number;
  damping: number;
  engine: number;
  duration: number;
  ease: number;
  delay: number;
}
export interface Endpoint {
  transform: (number | null)[];
  full: boolean[];
  logical_x: boolean;
  opacity: number | null;
  background: string | null;
  foreground: string | null;
  border: string | null;
  radius: string | null;
  border_width: number | null;
  shadow: number | null;
  width: number | null;
  height: number | null;
}
export interface Plan {
  mask: number;
  disabled: boolean;
  layout: boolean;
  looping: number;
  settings: Settings;
  enter_settings: Settings;
  exit_settings: Settings;
  transform: number[];
  full: boolean[];
  origin: number[];
  logical_x: boolean;
  enter_target: Endpoint;
  exit_target: Endpoint;
  enter: string[];
  exit: string[];
  style: string;
}
/** Animated stroke width is paint, not a CSS border-box inset. */
export function usesPaintedBorder(plan: Plan): boolean {
  return (
    !!(plan.mask & 16) ||
    plan.enter_target.border_width !== null ||
    plan.exit_target.border_width !== null
  );
}
const cache = new Map<string, { plan: Plan; bytes: number }>();
const maxBytes = 1024 * 1024;
let retained = 0;
export function motionPlan(classes: string, states: number, reduced: boolean): Plan {
  const key = `${states}:${reduced}:${classes}`,
    cached = cache.get(key);
  if (cached) {
    cache.delete(key);
    cache.set(key, cached);
    return cached.plan;
  }
  const text = getEngine().motion_compile(classes, states, reduced),
    plan: Plan = JSON.parse(text),
    bytes = (key.length + text.length) * 2;
  if (bytes <= maxBytes) {
    // Native caches retain 512 plans. A 64-entry browser cache thrashed while
    // walking the gallery's static text styles and interactive state variants.
    while (cache.size >= 512 || retained + bytes > maxBytes) {
      const oldest = cache.keys().next().value!;
      retained -= cache.get(oldest)!.bytes;
      cache.delete(oldest);
    }
    cache.set(key, { plan, bytes });
    retained += bytes;
  }
  return plan;
}
