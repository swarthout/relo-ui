import { getEngine } from '../core/engine.js';
import type { Mounted } from './renderer.js';
import { chromeShadow, color } from './style.js';
import {
  motionPlan,
  usesPaintedBorder,
  type Settings,
  type Endpoint,
  type Plan,
} from './motion-plan.js';
import { TextMotion } from './text-motion.js';
import { paintRange, paintScrollbar } from './range.js';
import { transition } from './motion-lifecycle.js';
interface Presentation {
  id: string;
  element: HTMLElement;
  node: Mounted;
  plan: Plan;
  target: number[];
  rows: number[];
  left: number;
  top: number;
  ghost?: boolean;
  pixels?: number;
  collapsing?: boolean;
  exiting?: boolean;
  settledHidden?: boolean;
  phaseActive?: boolean;
  painted?: number[];
  geometry?: object;
}
function lifecycleSize(plan: Plan) {
  return (
    plan.enter_target.width !== null ||
    plan.enter_target.height !== null ||
    plan.exit_target.width !== null ||
    plan.exit_target.height !== null
  );
}
function sized(entry: Presentation) {
  return !!(entry.plan.mask & 64) || lifecycleSize(entry.plan);
}
const STRIDE = 32,
  CAPACITY = 1024;
function shown(node: Mounted) {
  return node.node.shown && (node.node.type !== 'Popup' || node.node.props.value === true);
}
function resolvedRadius(radius: number, width: number, height: number): number {
  return Math.max(0, Math.min(radius, width / 2, height / 2));
}
function presentation(node: Mounted) {
  return node.node.type === 'Popup' ? (node.content as HTMLElement) : node.element;
}
function rgba(text: string): number[] {
  const numbers = text.match(/[\d.]+/g)?.map(Number) ?? [0, 0, 0, 0];
  return [numbers[0] / 255, numbers[1] / 255, numbers[2] / 255, numbers[3] ?? 1];
}
const displayColors = new Map<string, string>();
const linearColors = new Map<string, number[]>();
function cssColor(values: number[]): string {
  const key = values.join(',');
  const cached = displayColors.get(key);
  if (cached) return cached;
  const c = getEngine().motion_display_color(new Float64Array(values));
  const result = `rgba(${Math.round(c[0] * 255)},${Math.round(c[1] * 255)},${Math.round(c[2] * 255)},${c[3]})`;
  if (displayColors.size >= 128) displayColors.delete(displayColors.keys().next().value!);
  displayColors.set(key, result);
  return result;
}
function linear(text: string): number[] {
  let result = linearColors.get(text);
  if (!result) {
    result = Array.from(getEngine().motion_linear_color(new Float64Array(rgba(text))));
    if (linearColors.size >= 128) linearColors.delete(linearColors.keys().next().value!);
    linearColors.set(text, result);
  }
  return result;
}
export class MotionCoordinator {
  private readonly text = new TextMotion();
  captureText(nodes: Iterable<Mounted>, policy: 'system' | 'reduced' | 'off', epoch: number) {
    return epoch === this.epoch && policy === 'system' && !this.media.matches
      ? this.text.before(nodes)
      : undefined;
  }
  finishText(
    captures: ReturnType<MotionCoordinator['captureText']>,
    nodes: Iterable<Mounted>,
    policy: 'system' | 'reduced' | 'off',
  ) {
    if (policy !== 'system' || this.media.matches) this.text.clear();
    else if (captures) this.text.after(captures, nodes, this.now());
  }
  private rows = new Float64Array(CAPACITY * STRIDE);
  private used = new Set<number>();
  private firstFree = 0;
  private high = 0;
  private frame = 0;
  private disposed = false;
  private readonly entries = new Map<string, Presentation>();
  private readonly media = matchMedia('(prefers-reduced-motion: reduce)');
  private epoch = -1;
  private ghostCount = 0;
  private time = performance.now() / 1000;
  private real = this.time;
  private paused = document.hidden;
  private readonly controller = new AbortController();
  constructor(
    private readonly onFrame: () => void,
    refresh: () => void,
  ) {
    this.media.addEventListener('change', refresh, { signal: this.controller.signal });
  }
  private now() {
    const real = performance.now() / 1000;
    if (!this.paused) this.time += real - this.real;
    this.real = real;
    return this.time;
  }
  setVisible(visible: boolean) {
    this.now();
    this.paused = !visible;
    if (!visible) {
      cancelAnimationFrame(this.frame);
      this.frame = 0;
    } else this.wake();
  }
  begin(epoch: number) {
    if (epoch !== this.epoch) {
      this.clear();
      this.epoch = epoch;
    }
    getEngine().motion_sample(this.rows.subarray(0, this.high * STRIDE), this.now());
    for (const entry of this.entries.values())
      if (!entry.ghost) {
        if (
          !entry.exiting &&
          entry.rows.every((index) => index < 0 || this.rows[index * STRIDE + 17] === 0) &&
          entry.target[1] === 0 &&
          entry.target[2] === 0 &&
          entry.target[3] === 1 &&
          entry.target[4] === 1 &&
          entry.target[5] === 0
        )
          continue;
        entry.painted = undefined;
        this.paint(entry, entry.target);
        entry.element.style.transform = 'none';
        entry.painted = undefined;
      }
  }
  private allocate(value: number, channel: number): number {
    // Preserve first-fit reuse without rescanning the occupied prefix. A full
    // pool must fail immediately when many new presentations request channels.
    if (this.firstFree === CAPACITY) return -1;
    const index = this.firstFree;
    this.used.add(index);
    while (this.firstFree < CAPACITY && this.used.has(this.firstFree)) this.firstFree++;
    this.high = Math.max(this.high, index + 1);
    const row = this.rows.subarray(index * STRIDE, (index + 1) * STRIDE);
    row.fill(0);
    row[0] = row[2] = row[3] = value;
    row[13] = channel === 0 || (channel >= 6 && channel <= 17) ? 0.001 : 0.1;
    row[14] = 0.01;
    row[15] = channel === 0 || (channel >= 6 && channel <= 17) ? 0 : -1e9;
    row[16] = channel === 0 || (channel >= 6 && channel <= 17) ? 1 : 1e9;
    return index;
  }
  private configure(index: number, target: number, settings: Settings, animated: boolean) {
    const row = this.rows.subarray(index * STRIDE, (index + 1) * STRIDE);
    row[6] = settings.mass;
    row[7] = settings.stiffness;
    row[8] = settings.damping;
    row[9] = settings.engine;
    row[10] = settings.duration;
    row[11] = settings.ease;
    row[21] = settings.delay;
    getEngine().motion_retarget(row, target, this.now(), animated);
  }
  beforeUpdate(node: Mounted, nextShown: boolean, dark: boolean) {
    const entry = this.entries.get(node.node.id);
    if (!entry || !shown(node) || nextShown || entry.plan.disabled) return;
    const target = this.endpoint(entry, entry.plan.exit_target, dark);
    if (entry.plan.mask & 64) target[22] = 0;
    if (!entry.plan.exit.length && !(entry.plan.mask & 64)) return;
    const decision = transition(entry.plan, {
      initialized: true,
      shown: true,
      phaseActive: entry.phaseActive,
      requested: false,
      running: this.running(entry),
      visible: true,
    });
    entry.phaseActive = decision.phaseActive;
    entry.exiting = true;
    entry.settledHidden = false;
    entry.collapsing =
      !!(entry.plan.mask & 64) ||
      entry.plan.exit_target.width !== null ||
      entry.plan.exit_target.height !== null;
    const values = this.values(entry);
    entry.target = target;
    target.forEach((next, index) => {
      if (!decision.selects(index) || (next === values[index] && entry.rows[index] < 0)) return;
      if (entry.rows[index] < 0) entry.rows[index] = this.allocate(values[index], index);
      if (entry.rows[index] >= 0)
        this.configure(entry.rows[index], next, decision.settings, decision.animates(index));
    });
  }
  private running(entry: Presentation) {
    return entry.rows.some((index) => index >= 0 && this.rows[index * STRIDE + 17] !== 0);
  }
  isRetaining(id: string) {
    const entry = this.entries.get(id);
    return !!(
      entry?.exiting &&
      entry.rows.some((index) => index >= 0 && this.rows[index * STRIDE + 17] !== 0)
    );
  }
  isCollapsing(id: string) {
    return !!(this.entries.get(id)?.collapsing && this.isRetaining(id));
  }
  /** Retained visual exits keep their last frames after logical layout removes them. */
  preservesLayout(node: Mounted): boolean {
    for (let current: Mounted | undefined = node; current; current = current.parent)
      if (this.isRetaining(current.node.id) && !this.isCollapsing(current.node.id)) return true;
    return false;
  }
  private finishHidden(entry: Presentation) {
    if (!entry.exiting || entry.settledHidden || this.isRetaining(entry.id)) return;
    entry.settledHidden = true;
    entry.element.hidden = true;
    entry.node.extra.onPresentationHidden?.();
  }
  get layoutActive() {
    return [...this.entries.values()].some(
      (entry) =>
        !entry.ghost &&
        // Only live geometry channels need layout. A color or range-value spring
        // on a size-enabled control must not invalidate the whole surface.
        entry.rows.some(
          (index, channel) =>
            channel >= 21 && channel <= 28 && index >= 0 && this.rows[index * STRIDE + 17] !== 0,
        ),
    );
  }
  private values(entry: Presentation) {
    return entry.target.map((target, index) =>
      entry.rows[index] >= 0 ? this.rows[entry.rows[index] * STRIDE] : target,
    );
  }
  private targets(node: Mounted, plan: Plan, dark: boolean): number[] {
    const element = presentation(node),
      css = getComputedStyle(element),
      transform = [...plan.transform],
      width = node.extra.targetGeometry?.width ?? element.offsetWidth,
      height = node.extra.targetGeometry?.height ?? element.offsetHeight;
    for (let index = 0; index < 2; index++)
      if (plan.full[index])
        transform[index] *= index === 0 ? element.offsetWidth : element.offsetHeight;
    if (plan.logical_x && css.direction === 'rtl') transform[0] *= -1;
    const value = node.node.props.value;
    const values = Array.isArray(value) ? value : [value];
    return [
      Number(css.opacity),
      ...transform,
      ...linear(css.backgroundColor),
      ...linear(css.color),
      ...linear(css.borderColor),
      resolvedRadius(
        parseFloat(element.style.getPropertyValue('--relo-radius-target') || css.borderRadius) || 0,
        width,
        height,
      ),
      parseFloat(element.style.getPropertyValue('--relo-border-target') || css.borderWidth) || 0,
      Number(
        element.style.getPropertyValue('--relo-shadow-target') ||
          (css.boxShadow === 'none' ? 0 : 1),
      ),
      width,
      height,
      parseFloat(css.paddingTop),
      parseFloat(css.paddingRight),
      parseFloat(css.paddingBottom),
      parseFloat(css.paddingLeft),
      node.style.gapX,
      node.style.gapY,
      0,
      0,
      typeof values[0] === 'number' ? values[0] : 0,
      typeof values[1] === 'number' ? values[1] : 0,
    ];
  }
  private endpoint(entry: Presentation, endpoint: Endpoint, dark: boolean): number[] {
    const result = [...entry.target],
      element = entry.element;
    endpoint.transform.forEach((value, index) => {
      if (value !== null)
        result[index + 1] =
          value *
          (index < 2 && endpoint.full[index]
            ? index === 0
              ? element.offsetWidth
              : element.offsetHeight
            : 1);
    });
    if (
      endpoint.logical_x &&
      endpoint.transform[0] !== null &&
      entry.node.extra.direction === 'rtl'
    )
      result[1] *= -1;
    if (endpoint.opacity !== null) result[0] = endpoint.opacity;
    for (const [field, start] of [
      ['background', 6],
      ['foreground', 10],
      ['border', 14],
    ] as const) {
      const name = endpoint[field];
      if (name) {
        const probe = document.createElement('span');
        probe.style.color = color(entry.node.extra.paintNode ?? entry.node.node, name, dark);
        element.append(probe);
        const channels = linear(getComputedStyle(probe).color);
        probe.remove();
        result.splice(start, 4, ...channels);
      }
    }
    if (endpoint.radius)
      result[18] =
        (entry.node.extra.paintNode ?? entry.node.node).theme.radii[endpoint.radius] ??
        ({ none: 0, sm: 4, md: 6, lg: 8, xl: 12, '2xl': 16, full: 9999 } as Record<string, number>)[
          endpoint.radius
        ] ??
        0;
    if (endpoint.border_width !== null) result[19] = endpoint.border_width;
    if (endpoint.shadow !== null) result[20] = endpoint.shadow;
    if (endpoint.width !== null) result[21] = endpoint.width;
    if (endpoint.height !== null) result[22] = endpoint.height;
    result[18] = resolvedRadius(result[18], result[21], result[22]);
    return result;
  }
  commit(nodes: Iterable<Mounted>, policy: 'system' | 'reduced' | 'off', dark: boolean) {
    const ids = new Set<string>();
    const updates: { node: Mounted; plan: Plan; target?: number[] }[] = [];
    let loops = 0;
    if (policy !== 'system' || this.media.matches) {
      for (const [id, entry] of this.entries)
        if (entry.ghost) {
          this.release(entry);
          this.entries.delete(id);
          this.ghostCount--;
        }
    }
    for (const node of nodes) {
      if (node.extra.materialized === false) continue;
      ids.add(node.node.id);
      const existing = this.entries.get(node.node.id);
      // Style resolution may have overwritten sampled chrome even if the new
      // numeric targets are unchanged (for example, inherited visibility).
      if (existing && node.extra.paintDirty) existing.painted = undefined;
      const geometryUnchanged =
        existing &&
        existing.geometry === node.extra.layoutGeometry &&
        (parseFloat(node.element.style.left) || 0) === existing.left &&
        (parseFloat(node.element.style.top) || 0) === existing.top;
      if (
        !node.extra.paintDirty &&
        existing?.node === node &&
        !existing.exiting &&
        geometryUnchanged &&
        existing.rows.every((index) => index < 0 || this.rows[index * STRIDE + 17] === 0) &&
        !existing.plan.looping &&
        existing.target[1] === 0 &&
        existing.target[2] === 0 &&
        existing.target[3] === 1 &&
        existing.target[4] === 1 &&
        existing.target[5] === 0
      )
        continue;
      const states =
        (node.extra.selected ||
        node.node.props.selected ||
        (node.node.type === 'Checkable' && node.node.props.value === true)
          ? 1
          : 0) |
        (node.node.props.expanded ? 2 : 0) |
        (node.pressed ? 4 : 0) |
        (node.focused ? 8 : 0) |
        (node.node.props.validationMessage ? 16 : 0) |
        (node.extra.disabled ? 32 : 0);
      const reduced =
        policy !== 'system' || node.node.theme.motion !== 'system' || this.media.matches;
      const classes = node.extra.expanded ?? node.node.classes;
      const plan: Plan = { ...motionPlan(classes, states, reduced) };
      if (reduced) plan.disabled = true;
      updates.push({
        node,
        plan,
        target:
          shown(node) || (!existing && plan.mask & 64) ? this.targets(node, plan, dark) : undefined,
      });
      node.extra.paintDirty = false;
    }
    // Read presentation targets together. Interleaving computed-style/geometry
    // reads with paint writes forced a browser layout for each changed node.
    for (const { node, plan, target } of updates) {
      let entry = this.entries.get(node.node.id);
      if (entry) entry.geometry = node.extra.layoutGeometry;
      if (!shown(node)) {
        if (entry) {
          entry.node = node;
          entry.plan = plan;
          if (plan.disabled) {
            for (const row of entry.rows)
              if (row >= 0) this.configure(row, this.rows[row * STRIDE + 2], plan.settings, false);
          }
          entry.element.hidden = !this.isRetaining(entry.id);
          this.paint(entry, this.values(entry));
          this.finishHidden(entry);
        } else if (plan.mask & 64) {
          target![21] = node.parent?.element.offsetWidth ?? target![21];
          target![22] = 0;
          entry = {
            id: node.node.id,
            element: presentation(node),
            node,
            plan,
            geometry: node.extra.layoutGeometry,
            target: target!,
            rows: Array(33).fill(-1),
            left: 0,
            top: 0,
            exiting: true,
            collapsing: true,
          };
          this.entries.set(entry.id, entry);
        }
        continue;
      }
      if (!entry) {
        entry = {
          id: node.node.id,
          element: presentation(node),
          node,
          plan,
          geometry: node.extra.layoutGeometry,
          target: target!,
          rows: Array(33).fill(-1),
          left: parseFloat(node.element.style.left) || 0,
          top: parseFloat(node.element.style.top) || 0,
        };
        this.entries.set(entry.id, entry);
        const decision = transition(plan, {
          initialized: false,
          shown: true,
          requested: true,
          running: false,
          visible: true,
        });
        entry.phaseActive = decision.phaseActive;
        const seed = decision.seedEnter
          ? this.endpoint(entry, plan.enter_target, dark)
          : entry.target;
        entry.target.forEach((target, index) => {
          if (decision.selects(index)) {
            const row = this.allocate(seed[index], index);
            entry!.rows[index] = row;
            if (row >= 0) this.configure(row, target, decision.settings, decision.animates(index));
          }
        });
      } else {
        const targets = target!,
          left = parseFloat(node.element.style.left) || 0,
          top = parseFloat(node.element.style.top) || 0;
        entry.node = node;
        entry.element = presentation(node);
        const decision = transition(plan, {
          initialized: true,
          shown: !entry.exiting,
          phaseActive: entry.phaseActive,
          requested: true,
          running: this.running(entry),
          visible: true,
        });
        entry.phaseActive = decision.phaseActive;
        if (decision.resetVelocity) {
          const seed = this.endpoint(entry, plan.enter_target, dark);
          seed.forEach((value, index) => {
            const row = entry!.rows[index];
            if (row >= 0) {
              this.rows[row * STRIDE] =
                this.rows[row * STRIDE + 2] =
                this.rows[row * STRIDE + 3] =
                  value;
              this.rows[row * STRIDE + 1] =
                this.rows[row * STRIDE + 4] =
                this.rows[row * STRIDE + 17] =
                  0;
            }
          });
        }
        entry.exiting = false;
        entry.settledHidden = false;
        entry.element.hidden = false;
        entry.plan = plan;
        entry.collapsing = false;
        if (plan.layout && !plan.disabled) {
          for (const [index, delta] of [
            [29, entry.left - left],
            [30, entry.top - top],
          ])
            if (delta) {
              if (entry.rows[index] < 0) entry.rows[index] = this.allocate(0, index);
              const indexRow = entry.rows[index];
              if (indexRow >= 0) {
                const row = this.rows.subarray(indexRow * STRIDE, (indexRow + 1) * STRIDE),
                  s = plan.settings;
                row[6] = s.mass;
                row[7] = s.stiffness;
                row[8] = s.damping;
                row[9] = s.engine;
                row[10] = s.duration;
                row[11] = s.ease;
                row[21] = s.delay;
                getEngine().motion_rebase(row, delta, this.now(), true);
              }
            }
        }
        entry.left = left;
        entry.top = top;
        targets.forEach((target, index) => {
          const selected =
            decision.animates(index) &&
            !(index >= 31 && index <= 32 && node.extra.directManipulation);
          if (entry!.rows[index] < 0 && selected && target !== entry!.target[index])
            entry!.rows[index] = this.allocate(entry!.target[index], index);
          const row = entry!.rows[index];
          const loopChannel = plan.looping === 1 ? 5 : 0;
          if (
            plan.looping &&
            !plan.disabled &&
            index === loopChannel &&
            row >= 0 &&
            this.rows[row * STRIDE + 9] === plan.looping + 1
          )
            return;
          if (row >= 0 && index !== 29 && index !== 30)
            this.configure(row, target, decision.settings, selected);
        });
        entry.target = targets;
      }
      const rect = plan.looping ? node.element.getBoundingClientRect() : undefined;
      if (
        plan.looping &&
        !plan.disabled &&
        loops < 64 &&
        rect!.bottom > 0 &&
        rect!.top < innerHeight &&
        rect!.right > 0 &&
        rect!.left < innerWidth
      ) {
        loops++;
        const index = plan.looping === 1 ? 5 : 0;
        if (entry.rows[index] < 0) entry.rows[index] = this.allocate(entry.target[index], index);
        const rowIndex = entry.rows[index];
        if (rowIndex >= 0) {
          const row = this.rows.subarray(rowIndex * STRIDE, (rowIndex + 1) * STRIDE);
          if (row[9] !== plan.looping + 1) {
            row[9] = plan.looping + 1;
            row[5] = this.now();
          }
          row[17] = 1;
        }
      } else if (plan.looping) {
        const rowIndex = entry.rows[plan.looping === 1 ? 5 : 0];
        if (rowIndex >= 0) this.rows[rowIndex * STRIDE + 17] = 0;
      }
      this.paint(entry, this.values(entry));
    }
    for (const [id, entry] of this.entries)
      if (!entry.ghost && !ids.has(id)) {
        this.release(entry);
        this.entries.delete(id);
      }
    this.wake();
  }
  private depart(entry: Presentation, dark: boolean) {
    if (!entry.plan.exit.length || entry.plan.disabled || this.ghostCount >= 64) {
      this.release(entry);
      return;
    }
    this.paint(entry, this.values(entry));
    const rect = entry.element.getBoundingClientRect(),
      pixels = rect.width * rect.height;
    if (
      [...this.entries.values()]
        .filter((value) => value.ghost)
        .reduce((sum, value) => sum + (value.pixels ?? 0), pixels) > 4_000_000
    ) {
      this.release(entry);
      return;
    }
    const css = getComputedStyle(entry.element);
    const matrix = new DOMMatrixReadOnly(css.transform);
    const [ox, oy] = css.transformOrigin.split(' ').map(parseFloat);
    const width = entry.element.offsetWidth,
      height = entry.element.offsetHeight;
    const corners = [
      [0, 0],
      [width, 0],
      [0, height],
      [width, height],
    ].map(([x, y]) => ({
      x: matrix.a * (x - ox) + matrix.c * (y - oy) + ox + matrix.e,
      y: matrix.b * (x - ox) + matrix.d * (y - oy) + oy + matrix.f,
    }));
    const clone = entry.element.cloneNode(true) as HTMLElement;
    clone.inert = true;
    clone.setAttribute('aria-hidden', 'true');
    clone.removeAttribute('id');
    clone.dataset.reloExit = '';
    clone.querySelectorAll('[id]').forEach((node) => node.removeAttribute('id'));
    Object.assign(clone.style, {
      position: 'fixed',
      left: `${rect.left - Math.min(...corners.map((point) => point.x))}px`,
      top: `${rect.top - Math.min(...corners.map((point) => point.y))}px`,
      width: `${width}px`,
      height: `${height}px`,
      pointerEvents: 'none',
      margin: '0',
    });
    entry.element.parentElement?.closest('.relo-surface')?.append(clone);
    entry.ghost = true;
    entry.pixels = pixels;
    entry.element = clone;
    entry.id = `ghost-${++this.ghostCount}-${performance.now()}`;
    this.entries.set(entry.id, entry);
    const target = this.endpoint(entry, entry.plan.exit_target, dark),
      start = this.values(entry);
    entry.target = target;
    target.forEach((value, index) => {
      if (start[index] !== value) {
        if (entry.rows[index] < 0) entry.rows[index] = this.allocate(start[index], index);
        if (entry.rows[index] >= 0)
          this.configure(entry.rows[index], value, entry.plan.exit_settings, true);
      }
    });
  }
  remove(id: string, dark: boolean) {
    const entry = this.entries.get(id);
    if (entry) {
      this.entries.delete(id);
      this.depart(entry, dark);
    }
  }
  /** Physical virtualization ends a presentation, never logical presence. */
  forget(id: string) {
    const entry = this.entries.get(id);
    if (entry) {
      this.release(entry);
      this.entries.delete(id);
    }
  }
  private paint(entry: Presentation, values: number[]) {
    if (entry.painted?.every((value, index) => value === values[index])) return;
    entry.painted = values;
    const s = entry.element.style;
    s.opacity = String(values[0]);
    s.transformOrigin = `${entry.plan.origin[0] * 100}% ${entry.plan.origin[1] * 100}%`;
    s.transform =
      values[1] ||
      values[2] ||
      values[29] ||
      values[30] ||
      values[3] !== 1 ||
      values[4] !== 1 ||
      values[5]
        ? `translate(${values[1] + values[29]}px,${values[2] + values[30]}px) scale(${values[3]},${values[4]}) rotate(${values[5]}deg)`
        : 'none';
    s.backgroundColor = cssColor(values.slice(6, 10));
    s.color = cssColor(values.slice(10, 14));
    s.borderColor = cssColor(values.slice(14, 18));
    s.borderRadius = `${resolvedRadius(values[18], values[21], values[22])}px`;
    const paintedBorder = usesPaintedBorder(entry.plan);
    s.borderWidth = `${paintedBorder ? 0 : Math.max(0, values[19])}px`;
    s.boxShadow = chromeShadow(
      paintedBorder ? Math.max(0, values[19]) : 0,
      s.borderColor,
      values[20],
    );
    if (sized(entry)) {
      s.width = `${Math.max(0, values[21])}px`;
      s.height = `${Math.max(0, values[22])}px`;
    }
    if (entry.plan.mask & 128) {
      s.paddingTop = `${values[23]}px`;
      s.paddingRight = `${values[24]}px`;
      s.paddingBottom = `${values[25]}px`;
      s.paddingLeft = `${values[26]}px`;
    }
    if (entry.plan.mask & 256) {
      const props = entry.node.node.props;
      if (entry.node.node.type === 'Range') {
        paintRange(entry.node, Array.isArray(props.value) ? values.slice(31, 33) : [values[31]]);
        entry.node.content?.querySelectorAll('input').forEach((input, index) => {
          input.setAttribute(
            'aria-valuenow',
            String(Array.isArray(props.value) ? props.value[index] : props.value),
          );
        });
      } else if (entry.node.node.type === 'Scrollbar') {
        paintScrollbar(entry.node, values[31]);
      } else if (
        entry.node.node.type === 'Meter' &&
        props.value !== null &&
        props.value !== undefined
      ) {
        (entry.node.content as HTMLProgressElement).value = values[31] - (props.min ?? 0);
        entry.node.content!.setAttribute('aria-valuenow', String(props.value));
      }
    }
  }
  overrides(id: string) {
    const entry = this.entries.get(id);
    if (!entry) return {};
    const v = this.values(entry);
    return {
      ...(sized(entry)
        ? { width: { fixed: Math.max(0, v[21]) }, height: { fixed: Math.max(0, v[22]) } }
        : {}),
      ...(entry.plan.mask & 128 ? { gapX: v[27], gapY: v[28] } : {}),
    };
  }
  /** A layout pass may change an intrinsic target without a document update. */
  layoutTarget(id: string, size: { width: number; height: number }) {
    const entry = this.entries.get(id);
    if (!entry || entry.exiting) return;
    if (!sized(entry)) {
      if (entry.target[21] === size.width && entry.target[22] === size.height) return;
      entry.target[21] = size.width;
      entry.target[22] = size.height;
      // Host resize is geometry, not a fresh authored transition. Update
      // measured targets immediately so subsequent reversals start in bounds.
      for (let axis = 0; axis < 2; axis++) {
        if (!entry.plan.full[axis]) continue;
        const value =
          entry.plan.transform[axis] *
          (axis ? size.height : size.width) *
          (!axis && entry.plan.logical_x && entry.node.extra.direction === 'rtl' ? -1 : 1);
        entry.target[axis + 1] = value;
        const row = entry.rows[axis + 1];
        if (row >= 0) this.configure(row, value, entry.plan.settings, false);
      }
      const rawRadius = parseFloat(entry.element.style.getPropertyValue('--relo-radius-target'));
      if (Number.isFinite(rawRadius)) {
        const radius = resolvedRadius(rawRadius, size.width, size.height);
        if (radius !== entry.target[18]) {
          entry.target[18] = radius;
          if (entry.rows[18] >= 0)
            this.configure(entry.rows[18], radius, entry.plan.settings, false);
        }
      }
      entry.painted = undefined;
      this.paint(entry, this.values(entry));
      return;
    }
    for (const [index, target] of [
      [21, size.width],
      [22, size.height],
    ]) {
      if (entry.target[index] === target) continue;
      entry.target[index] = target;
      const row = entry.rows[index];
      if (row >= 0) this.configure(row, target, entry.plan.settings, !entry.plan.disabled);
    }
  }
  /** Only active geometry channels override the immutable authored layout. */
  layoutOverrides(id: string):
    | {
        width?: number;
        height?: number;
        padding?: number[];
        gapX?: number;
        gapY?: number;
        shown?: boolean;
      }
    | undefined {
    const entry = this.entries.get(id);
    if (
      !entry ||
      entry.ghost ||
      !entry.rows.some(
        (row, channel) =>
          channel >= 21 && channel <= 28 && row >= 0 && this.rows[row * STRIDE + 17] !== 0,
      )
    )
      return;
    const values = this.values(entry);
    return {
      ...(sized(entry) ? { width: Math.max(0, values[21]), height: Math.max(0, values[22]) } : {}),
      ...(entry.plan.mask & 128
        ? { padding: values.slice(23, 27), gapX: values[27], gapY: values[28] }
        : {}),
      ...(!entry.node.node.shown ? { shown: true } : {}),
    };
  }
  paintAll() {
    for (const entry of this.entries.values()) this.paint(entry, this.values(entry));
  }
  private wake() {
    if (
      this.disposed ||
      this.paused ||
      this.frame ||
      (!this.text.active && ![...this.used].some((index) => this.rows[index * STRIDE + 17] !== 0))
    )
      return;
    this.frame = requestAnimationFrame(() => {
      this.frame = 0;
      const layout = this.layoutActive;
      // Capture activity before sampling: a row can settle in this sample and
      // still needs its final value painted. Static siblings need no frame work.
      const moving = [...this.entries.values()].filter((entry) =>
        entry.rows.some((index) => index >= 0 && this.rows[index * STRIDE + 17] !== 0),
      );
      getEngine().motion_sample(this.rows.subarray(0, this.high * STRIDE), this.now());
      if (layout) this.onFrame();
      for (const entry of moving) this.paint(entry, this.values(entry));
      this.text.sample(this.now(), this.layoutActive);
      for (const [id, entry] of this.entries) {
        this.finishHidden(entry);
        if (!this.running(entry)) entry.phaseActive = false;
        if (
          entry.ghost &&
          entry.rows.every((index) => index < 0 || this.rows[index * STRIDE + 17] === 0)
        ) {
          entry.element.remove();
          this.release(entry);
          this.entries.delete(id);
          this.ghostCount--;
        }
      }
      this.wake();
    });
  }
  private release(entry: Presentation) {
    for (const index of entry.rows)
      if (index >= 0) {
        this.rows[index * STRIDE + 17] = 0;
        this.used.delete(index);
        this.firstFree = Math.min(this.firstFree, index);
      }
    if (entry.ghost) entry.element.remove();
    while (this.high && !this.used.has(this.high - 1)) this.high--;
  }
  clear() {
    this.text.clear();
    cancelAnimationFrame(this.frame);
    this.frame = 0;
    for (const entry of this.entries.values()) this.release(entry);
    this.entries.clear();
    this.used.clear();
    this.firstFree = 0;
    this.high = 0;
    this.ghostCount = 0;
  }
  dispose() {
    this.clear();
    this.controller.abort();
    this.disposed = true;
  }
}
