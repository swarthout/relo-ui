import { getEngine } from '../core/engine.js';
import type { Mounted } from './renderer.js';
import { motionPlan } from './motion-plan.js';

export interface TextCapture {
  image: HTMLElement;
  signature: string;
  pixels: number;
}
interface Effect {
  signature: string;
  node: Mounted;
  layer: HTMLElement;
  old: HTMLElement;
  next: HTMLElement;
  opacity: string;
  row: Float64Array;
  pixels: number;
}
const typography = [
  'font',
  'color',
  'letter-spacing',
  'word-spacing',
  'white-space',
  'text-align',
  'text-decoration',
  'text-transform',
  'direction',
  'overflow-wrap',
  'word-break',
  'line-height',
  'display',
  '-webkit-line-clamp',
  '-webkit-box-orient',
  'overflow',
];

/** Inert DOM copies freeze browser-shaped text while real layout keeps running. */
export class TextMotion {
  private readonly effects = new Map<string, Effect>();
  private capture(node: Mounted, blend: boolean): TextCapture | undefined {
    const content = node.content as HTMLElement,
      box = content.getBoundingClientRect(),
      css = getComputedStyle(content),
      pixels = box.width * box.height;
    if (
      !box.width ||
      !box.height ||
      pixels > 1_000_000 ||
      box.bottom < 0 ||
      box.top > innerHeight ||
      box.right < 0 ||
      box.left > innerWidth ||
      node.element.closest('[hidden],[inert]')
    )
      return;
    const existing = blend ? this.effects.get(node.node.id) : undefined;
    const image = existing
      ? (existing.layer.cloneNode(true) as HTMLElement)
      : (content.cloneNode(true) as HTMLElement);
    // Repeated reversals have a bounded presentation history, just as raster captures do.
    if (image.querySelectorAll('*').length > 128 || (image.textContent?.length ?? 0) > 65_536)
      return;
    image.removeAttribute('id');
    image.removeAttribute('role');
    image.removeAttribute('data-relo-text-crossfade');
    image
      .querySelectorAll('[data-relo-text-crossfade]')
      .forEach((element) => element.removeAttribute('data-relo-text-crossfade'));
    image.querySelectorAll('[id]').forEach((element) => element.removeAttribute('id'));
    if (!existing) {
      for (const property of typography)
        image.style.setProperty(property, css.getPropertyValue(property));
      Object.assign(image.style, {
        position: 'absolute',
        left: `${content.offsetLeft}px`,
        top: `${content.offsetTop}px`,
        width: `${box.width}px`,
        height: `${box.height}px`,
        opacity: '1',
        margin: '0',
        pointerEvents: 'none',
      });
    }
    return {
      image,
      pixels: existing ? existing.pixels : pixels,
      signature: `${content.textContent}|${box.width}|${box.height}|${typography.map((key) => css.getPropertyValue(key)).join('|')}`,
    };
  }
  before(nodes: Iterable<Mounted>) {
    const captures = new Map<string, TextCapture>();
    // Resolve inherited opt-in once per branch. Rewalking every text leaf's
    // ancestry repeatedly compiled/looked up the same plans in large screens.
    // Keep this local: parentage and classes can change on the next commit.
    const inherited = new Map<Mounted, boolean>();
    const opted = (node: Mounted): boolean => {
      const cached = inherited.get(node);
      if (cached !== undefined) return cached;
      const plan = motionPlan(node.extra.expanded ?? node.node.classes, 0, false);
      const value = !!(plan.mask & 192) || !!(node.parent && opted(node.parent));
      inherited.set(node, value);
      return value;
    };
    let pixels = 0;
    for (const node of nodes) {
      if (
        node.node.type !== 'Text' ||
        node.node.theme.motion !== 'system' ||
        !opted(node) ||
        captures.size >= 64
      )
        continue;
      const capture = this.capture(node, true);
      if (capture && pixels + capture.pixels <= 4_000_000) {
        captures.set(node.node.id, capture);
        pixels += capture.pixels;
      }
    }
    return captures;
  }
  after(captures: Map<string, TextCapture>, nodes: Iterable<Mounted>, now: number) {
    const retained = new Set<string>();
    let pixels = [...this.effects.values()].reduce((sum, effect) => sum + effect.pixels, 0);
    for (const node of nodes) {
      retained.add(node.node.id);
      const old = captures.get(node.node.id);
      if (!old) continue;
      const next = this.capture(node, false);
      const previous = this.effects.get(node.node.id);
      // During a reversal the live layout can already match the destination,
      // while the visible blended layer still contains the previous target.
      if (!next || (!previous && old.signature === next.signature)) continue;
      if (previous?.signature === next.signature) continue;
      if (previous) {
        pixels -= previous.pixels;
        this.release(previous);
        this.effects.delete(node.node.id);
      }
      if (this.effects.size >= 64 || pixels + old.pixels + next.pixels > 4_000_000) continue;
      const layer = document.createElement('span');
      layer.dataset.reloTextCrossfade = '';
      layer.inert = true;
      layer.setAttribute('aria-hidden', 'true');
      layer.style.cssText = 'position:absolute;left:0;top:0;pointer-events:none;overflow:visible';
      const row = new Float64Array(32);
      row[2] = row[3] = 0;
      row[9] = 1;
      row[10] = 0.15;
      row[11] = 0;
      row[13] = 0.001;
      row[14] = 0.01;
      row[16] = 1;
      getEngine().motion_retarget(row, 1, now, true);
      const content = node.content as HTMLElement;
      const effect = {
        node,
        layer,
        signature: next.signature,
        old: old.image,
        next: next.image,
        opacity: content.style.opacity,
        row,
        pixels: old.pixels + next.pixels,
      };
      content.style.opacity = '0';
      next.image.style.opacity = '0';
      layer.append(old.image, next.image);
      node.element.append(layer);
      this.effects.set(node.node.id, effect);
      pixels += effect.pixels;
    }
    for (const [id, effect] of this.effects)
      if (
        !retained.has(id) ||
        !effect.node.node.shown ||
        effect.node.element.closest('[hidden],[inert]')
      ) {
        this.release(effect);
        this.effects.delete(id);
      }
  }
  private release(effect: Effect) {
    (effect.node.content as HTMLElement).style.opacity = effect.opacity;
    effect.layer.remove();
  }
  sample(now: number, layoutActive: boolean) {
    for (const [id, effect] of this.effects) {
      getEngine().motion_sample(effect.row, now);
      effect.old.style.opacity = String(1 - effect.row[0]);
      effect.next.style.opacity = String(effect.row[0]);
      if (!effect.row[17] && !layoutActive) {
        this.release(effect);
        this.effects.delete(id);
      }
    }
  }
  get active() {
    return this.effects.size > 0;
  }
  clear() {
    for (const effect of this.effects.values()) this.release(effect);
    this.effects.clear();
  }
}
