import { getEngine } from '../core/engine.js';
import { fail } from '../core/value.js';
import { measureInput } from './inputs.js';
import { IntrinsicMeasurements, textMeasurementStyle } from './measurement.js';
import { measureList } from './lists.js';
import { presentationSize } from './presentation.js';
import type { Mounted } from './renderer.js';
import type { MotionCoordinator } from './motion.js';

interface Handle {
  slot: number;
  generation: number;
}
interface Frame {
  x: number;
  y: number;
  width: number;
  height: number;
}
interface NativeFrame {
  frame: Frame;
  parent: Handle | null;
}
interface Insets {
  padding: number[];
  border: number[];
}
interface Description {
  key: string;
  kind: string;
  source: Record<string, unknown>;
  properties: Record<string, unknown>;
  intrinsicRevision: number | null;
  children: Input[];
}
type Input = Description | { reuse: Handle };
interface Cached {
  revision: number;
  epoch: number;
  rootSize: string;
  handle: Handle;
  key: string;
}
const address = (node: Handle) => `${node.slot}:${node.generation}`;

/** Native DOM widgets provide leaf metrics; retained Rust owns container layout. */
export class DomLayout {
  private readonly engine = new (getEngine().WasmPresentation)(1);
  private readonly cached = new WeakMap<Mounted, Cached>();
  private readonly nodes = new Map<string, Mounted>();
  private readonly handles = new Map<string, Handle>();
  private readonly logicalIDs = new Map<string, string>();
  private readonly styles = new WeakMap<Mounted, Insets>();
  private readonly styleKeys = new WeakMap<Mounted, { key: unknown; epoch: number }>();
  private readonly typography = new WeakMap<Mounted, string>();
  private readonly textMetrics: IntrinsicMeasurements;
  private readonly ownsTextMetrics: boolean;
  private readonly targets = new Map<string, Frame>();
  private readonly scopes = new Map<Mounted, DomLayout>();
  private epoch = 0;
  private phase: 'idle' | 'layout' | 'closing' | 'closed' = 'idle';
  private invalidated = false;
  private size = { width: 0, height: 0 };
  private get closing() {
    return this.phase === 'closing' || this.phase === 'closed';
  }
  constructor(
    private readonly motion: MotionCoordinator,
    private readonly rendering: () => boolean,
    textMetrics?: IntrinsicMeasurements,
  ) {
    this.ownsTextMetrics = !textMetrics;
    this.textMetrics = textMetrics ?? new IntrinsicMeasurements();
  }
  invalidate() {
    if (this.closing) return;
    this.epoch++;
    this.textMetrics.clear();
    this.invalidated = true;
    if (this.phase === 'idle') this.flushInvalidation();
    for (const scope of this.scopes.values()) scope.invalidate();
  }
  private flushInvalidation() {
    if (!this.invalidated) return;
    this.invalidated = false;
    this.engine.invalidate_all_intrinsics();
  }
  layout(root: Mounted, width: number, height?: number): { width: number; height: number } {
    if (this.closing || this.phase === 'layout') return this.size;
    this.phase = 'layout';
    try {
      this.size = this.performLayout(root, width, height);
      return this.size;
    } catch (error) {
      if (this.closing) return this.size;
      throw error;
    } finally {
      // Firefox can deliver pagehide during a synchronous DOM measurement.
      // Release the Wasm owner only after its mutable call has returned.
      if (this.closing) this.release();
      else {
        this.phase = 'idle';
        this.flushInvalidation();
      }
    }
  }
  private performLayout(root: Mounted, width: number, height?: number) {
    const candidates: [Mounted, number, string, string][] = [];
    const aliases = new Map<string, string>();
    const describe = (
      value: Mounted,
      isRoot = false,
      paging?: { pages?: number; page?: boolean },
      parentKey = '',
    ): Input => {
      const revision = value.extra.geometryRevision ?? 0;
      const key = parentKey
        ? `${parentKey}/${value.extra.layoutIdentity}`
        : value.extra.layoutIdentity;
      const rootSize = `${isRoot ? `${width}:${height}` : ''}|${paging?.pages ?? ''}:${paging?.page ?? ''}`;
      const prior = this.cached.get(value);
      if (
        prior &&
        prior.revision === revision &&
        prior.epoch === this.epoch &&
        prior.rootSize === rootSize &&
        prior.key === key
      )
        return { reuse: prior.handle };
      const insets = this.readInsets(value);
      let childPaging: typeof paging;
      let role: unknown;
      if (paging?.page) role = { page: paging.pages };
      else if (paging) {
        const pages = value.node.type === 'Row' ? Math.max(1, value.children.length) : undefined;
        role = pages ? { strip: pages } : 'wrapper';
        childPaging = pages ? { pages, page: true } : paging;
      }
      if (
        value.node.type === 'Scroll' &&
        value.node.props.pageExtent === 'viewport' &&
        value.node.props.axis === 'horizontal'
      )
        childPaging = {};
      const source = {
        kind: value.node.type,
        classes: value.extra.expanded ?? value.node.classes,
        props: value.node.props,
        padding: insets.padding,
        border: insets.border,
        rtl: value.extra.direction === 'rtl',
        shown: value.node.shown,
        stacked: value.parent?.node.type === 'Overlay',
        paging: role,
        fillWidth: isRoot,
        fillHeight: isRoot && height !== undefined,
        scrollChild: value.parent?.node.type === 'Scroll',
      };
      this.styles.set(
        value,
        value.node.type === 'Popup' ? { padding: [0, 0, 0, 0], border: [0, 0, 0, 0] } : insets,
      );
      if (
        value.content instanceof HTMLElement &&
        ['Text', 'Button', 'RichText'].includes(value.node.type)
      )
        this.typography.set(value, textMeasurementStyle(value.content));
      const separate = value.node.type === 'Popup' || value.node.type === 'List';
      const children = separate
        ? []
        : value.children.map((child) => describe(child, false, childPaging, key));
      candidates.push([value, revision, rootSize, key]);
      aliases.set(key, value.node.id);
      return {
        key,
        kind: value.node.type,
        source,
        properties: { materialized: value.extra.materialized !== false },
        intrinsicRevision: children.length || value.node.type === 'Popup' ? null : revision,
        children,
      };
    };
    const prepared = JSON.parse(this.engine.prepare(JSON.stringify(describe(root, true)), false));
    const batch = JSON.parse(this.engine.commit(prepared.token));
    for (const operation of batch.operations) {
      if (operation.op === 'create') {
        const id = aliases.get(operation.key)!;
        this.handles.set(id, operation.node);
        this.logicalIDs.set(address(operation.node), id);
      }
      if (operation.op === 'retire') {
        const id = this.logicalIDs.get(address(operation.node));
        if (id && address(this.handles.get(id)!) === address(operation.node))
          this.handles.delete(id);
        this.logicalIDs.delete(address(operation.node));
        this.nodes.delete(address(operation.node));
        this.targets.delete(address(operation.node));
      }
    }
    for (const [value, revision, rootSize, key] of candidates) {
      const handle = this.handles.get(value.node.id)!;
      this.cached.set(value, { revision, epoch: this.epoch, rootSize, handle, key });
      this.nodes.set(address(handle), value);
    }
    const measure = (raw: string) => {
      const request = JSON.parse(raw),
        value = this.nodes.get(request.node)!;
      return JSON.stringify(this.measure(value, request));
    };
    const targets = JSON.parse(this.engine.compute_targets(width, height, measure));
    if (this.closing) return this.size;
    for (const positioned of targets.frames)
      this.targets.set(address(positioned.node), positioned.frame);
    for (const [key, value] of this.nodes) {
      const frame = this.targets.get(key);
      if (!frame || this.motion.preservesLayout(value)) continue;
      value.extra.targetGeometry = frame;
      if (!this.rendering()) this.motion.layoutTarget(value.node.id, frame);
    }
    const overrides = this.rendering()
      ? []
      : [...this.nodes].flatMap(([key, value]) => {
          const values = this.motion.layoutOverrides(value.node.id);
          return values ? [{ node: this.handles.get(value.node.id)!, values }] : [];
        });
    this.engine.set_layout_overrides(JSON.stringify(overrides));
    const frames = JSON.parse(this.engine.compute(width, height, measure));
    if (this.closing) return this.size;
    for (const positioned of frames.frames)
      this.apply(this.nodes.get(address(positioned.node))!, positioned.frame, positioned.native);
    for (const [value, scope] of this.scopes)
      if (value.controller.signal.aborted) {
        scope.dispose();
        this.scopes.delete(value);
      }
    for (const value of this.nodes.values()) {
      if (this.closing) break;
      this.layoutSeparate(value);
    }
    return {
      width: parseFloat(root.element.style.width),
      height: parseFloat(root.element.style.height),
    };
  }
  private readInsets(value: Mounted) {
    const prior = this.styles.get(value);
    if (
      prior &&
      this.styleKeys.get(value)?.key === value.extra.geometryKey &&
      this.styleKeys.get(value)?.epoch === this.epoch
    )
      return { padding: prior.padding, border: prior.border };
    const detached = !value.element.isConnected;
    const visibility = value.element.style.visibility;
    // Only a compiler-proven inert wrapper can be detached. Probe its own CSS
    // in the physical parent's context; no editor or child is moved. Cache by
    // authored style so ordinary text edits never repeat this probe.
    if (detached) {
      value.element.style.visibility = 'hidden';
      value.childHost.append(value.element);
    }
    try {
      const css = getComputedStyle(value.element);
      const edges = (prefix: 'padding' | 'border') =>
        ['Top', 'Right', 'Bottom', 'Left'].map(
          (edge) =>
            parseFloat(
              css[
                `${prefix}${edge}${prefix === 'border' ? 'Width' : ''}` as keyof CSSStyleDeclaration
              ] as string,
            ) || 0,
        );
      const result = { padding: edges('padding'), border: edges('border') };
      this.styleKeys.set(value, { key: value.extra.geometryKey, epoch: this.epoch });
      return result;
    } finally {
      if (detached) {
        value.element.remove();
        value.element.style.visibility = visibility;
      }
    }
  }
  private measure(value: Mounted, request: any) {
    const elements = [value.content, value.extra.inputBox].filter(
      (element): element is HTMLElement => element instanceof HTMLElement,
    );
    const saved = elements.map((element) => [
      element.style.width,
      element.style.height,
      element.style.maxWidth,
    ]);
    let restore = false;
    try {
      const known = request.knownWidth;
      const available = request.availableWidth;
      const limit = available.definite as number | undefined;
      const width = known ?? limit ?? (available === 'minContent' ? 44 : 240);
      let measured: { width: number; height: number };
      if (value.extra.inputBox) {
        restore = true;
        measured = { width, height: measureInput(value, width) };
      } else if (value.adapter?.measure) measured = value.adapter.measure(width);
      else if (value.node.type === 'List')
        measured = { width, height: Math.min(300, value.extra.totalHeight ?? 0) };
      else if (value.node.type === 'Range') measured = { width, height: 48 };
      else if (value.node.type === 'Image') measured = { width: 96, height: 160 };
      else if (value.node.type === 'Icon')
        measured = { width: value.node.props.size ?? 24, height: value.node.props.size ?? 24 };
      else if (value.node.type === 'Divider')
        measured =
          value.node.props.orientation === 'vertical'
            ? { width: 1, height: request.knownHeight ?? 24 }
            : { width: 1, height: 1 };
      else if (value.content) {
        const content = value.content;
        const probe = () => {
          restore = true;
          // A target proposal must not be clamped by the widget's previous frame.
          // Read untransformed layout metrics so ancestor scale/rotation cannot
          // feed back into intrinsic text size during an animation.
          content.style.maxWidth = 'none';
          content.style.height = 'auto';
          content.style.width =
            known === null
              ? available === 'minContent'
                ? 'min-content'
                : 'max-content'
              : `${known}px`;
          const read = () => {
            const css = getComputedStyle(content);
            const extra = (axis: 'width' | 'height') =>
              css.boxSizing === 'border-box'
                ? 0
                : (axis === 'width'
                    ? ['paddingLeft', 'paddingRight', 'borderLeftWidth', 'borderRightWidth']
                    : ['paddingTop', 'paddingBottom', 'borderTopWidth', 'borderBottomWidth']
                  ).reduce(
                    (sum, name) =>
                      sum + (parseFloat(css[name as keyof CSSStyleDeclaration] as string) || 0),
                    0,
                  );
            return {
              width: parseFloat(css.width) + extra('width'),
              height: parseFloat(css.height) + extra('height'),
            };
          };
          let rect = read();
          if (known === null && limit !== undefined && rect.width > limit) {
            content.style.width = `${limit}px`;
            rect = read();
          }
          return rect;
        };
        const typography = this.typography.get(value);
        measured =
          typography && content instanceof HTMLElement
            ? this.textMetrics.measure(
                JSON.stringify([
                  value.node.type,
                  typography,
                  content.innerHTML,
                  known === null ? available : known,
                ]),
                probe,
              )
            : probe();
      } else measured = { width: 0, height: 0 };
      if (
        !Number.isFinite(measured.width) ||
        !Number.isFinite(measured.height) ||
        measured.width < 0 ||
        measured.height < 0
      )
        fail('Invalid native DOM measurement');
      return { width: measured.width, height: measured.height, firstBaseline: null };
    } finally {
      if (restore)
        elements.forEach((element, index) => {
          element.style.width = saved[index][0];
          element.style.height = saved[index][1];
          element.style.maxWidth = saved[index][2];
        });
    }
  }
  private apply(value: Mounted, logical: Frame, native?: NativeFrame) {
    // Hidden layout frames are zeroed by Rust. An opacity/transform-only exit
    // still draws its old subtree; applying those frames rewraps its live text
    // at the origin before it fades. Size exits continue using real layout.
    if (this.motion.preservesLayout(value)) return;
    value.extra.layoutGeometry = logical;
    if (!native) return;
    const frame = native.frame;
    const style = this.styles.get(value)!;
    const [pt, pr, pb, pl] = this.motion.layoutOverrides(value.node.id)?.padding ?? style.padding;
    const [bt, br, bb, bl] = style.border;
    const inner = {
      width: Math.max(0, frame.width - pl - pr - bl - br),
      height: Math.max(0, frame.height - pt - pb - bt - bb),
    };
    const parent = native.parent ? this.nodes.get(address(native.parent)) : undefined,
      scroll = parent?.node.type === 'Scroll';
    const insets = parent && this.styles.get(parent);
    Object.assign(value.element.style, {
      left: `${frame.x - (insets ? insets.border[3] + (scroll ? insets.padding[3] : 0) : 0)}px`,
      top: `${frame.y - (insets ? insets.border[0] + (scroll ? insets.padding[0] : 0) : 0)}px`,
      width: `${frame.width}px`,
      height: `${frame.height}px`,
    });
    // CSS border boxes cannot shrink below their insets. Rust's allocation
    // still reaches zero; clip native paint to that allocation during collapse.
    // Children retain their identity, padding and editing buffers.
    const allocation = this.motion.layoutOverrides(value.node.id);
    value.element.style.clipPath =
      allocation?.width !== undefined || allocation?.height !== undefined
        ? `polygon(0 0,${frame.width}px 0,${frame.width}px ${frame.height}px,0 ${frame.height}px)`
        : '';
    if (value.node.type === 'Scroll' || value.node.type === 'List')
      Object.assign(value.content!.style, {
        position: 'absolute',
        left: `${pl}px`,
        top: `${pt}px`,
        width: `${inner.width}px`,
        height: `${inner.height}px`,
      });
    else if (value.extra.inputBox) measureInput(value, inner.width, inner.height);
    else if (value.content)
      Object.assign(value.content.style, {
        width: `${inner.width}px`,
        height: `${inner.height}px`,
      });
    if (value.node.type === 'Pressable' || value.node.type === 'Checkable')
      Object.assign(value.content!.style, {
        position: 'absolute',
        left: '0px',
        top: '0px',
        width: `${frame.width}px`,
        height: `${frame.height}px`,
        border: '0',
        borderRadius: 'inherit',
        background: 'transparent',
      });
  }
  private scope(root: Mounted) {
    let value = this.scopes.get(root);
    if (!value) {
      value = new DomLayout(this.motion, this.rendering, this.textMetrics);
      this.scopes.set(root, value);
    }
    return value;
  }
  private layoutSeparate(value: Mounted) {
    if (value.node.type === 'List') {
      const width = (value.content as HTMLElement).clientWidth;
      measureList(value, width, (child) => this.scope(child).layout(child, width));
    } else if (value.node.type === 'Popup' && value.node.props.value && value.node.shown) {
      const bounds = presentationSize(value);
      const height = Math.max(
        0,
        ...value.children.map((child) => this.scope(child).layout(child, bounds.width).height),
      );
      value.childHost.style.width = `${bounds.width}px`;
      value.childHost.style.height = `${height}px`;
      if (value.node.props.mode !== 'edge')
        value.content!.style.height = `${Math.min(bounds.height, height + 32)}px`;
    }
  }
  dispose() {
    if (this.closing) return;
    if (this.phase === 'layout') {
      this.phase = 'closing';
      for (const scope of this.scopes.values()) scope.dispose();
      return;
    }
    this.release();
  }
  private release() {
    if (this.phase === 'closed') return;
    this.phase = 'closed';
    this.engine.free();
    for (const scope of this.scopes.values()) scope.dispose();
    this.scopes.clear();
    this.nodes.clear();
    this.handles.clear();
    this.logicalIDs.clear();
    this.targets.clear();
    if (this.ownsTextMetrics) this.textMetrics.clear();
  }
}
