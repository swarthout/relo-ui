import { captureList, listWindow } from './lists.js';
import { RemoteSession, type RenderNode, type Attachment } from '../core/session.js';
import { fail, type JsonValue } from '../core/value.js';
import {
  type ComponentAdapter,
  type ComponentContext,
  type ComponentHost,
} from '../core/contracts.js';
import { paint, color, surfaceCSS, layoutStyle, type LayoutStyle } from './style.js';
import {
  initializeAdvanced,
  updateAdvanced,
  activate,
  coordinateSelection,
  visible,
  selected,
  type PrimitiveHost,
} from './primitives.js';
import { initializeScroll, captureScroll, finishScroll, scrollCommand } from './scroll.js';
import { MotionCoordinator } from './motion.js';
import { DomLayout } from './shared-layout.js';
import { MountPlan } from './mount-plan.js';
import { initializeInput, updateInput, measureInput, inputCSS } from './inputs.js';
import { namedIcons } from './icons.js';
import { rangeCSS } from './range.js';
import { coordinateTables } from './accessibility.js';
import { DefaultImageLoader, MountedImage, imageCSS, type RemoteImageLoader } from './images.js';
import { presentationCSS, presentationSize, positionPresentation } from './presentation.js';
import { themedNode, validateTheme, type RemoteTheme } from './theme.js';

export const supportedBuiltins = new Set([
  'Column',
  'Row',
  'Overlay',
  'View',
  'Theme',
  'Direction',
  'Text',
  'Button',
  'TextField',
  'TextArea',
  'Toggle',
  'Progress',
  'Image',
  'Icon',
  'Pressable',
  'Scroll',
  'Spacer',
  'Divider',
  'Grid',
  'Checkable',
  'SelectionGroup',
  'Range',
  'Meter',
  'Popup',
  'Gesture',
  'RichText',
  'Split',
  'Scrollbar',
  'List',
]);
export interface MountOptions {
  session: RemoteSession;
  sizing?: 'content' | 'viewport';
  theme?: 'system' | 'light' | 'dark';
  direction?: 'ltr' | 'rtl';
  tokens?: RemoteTheme;
  imageLoader?: RemoteImageLoader;
  imageAllowed?: (url: URL) => boolean;
  imageBaseUrl?: string | URL;
  componentHosts?: ReadonlyMap<symbol, unknown>;
}
export interface DomAdapter<P = any> extends ComponentAdapter<P> {
  element: HTMLElement;
  childrenHost?: HTMLElement;
  measure?(width: number): { width: number; height: number };
  layout?(size: { width: number; height: number }): void;
}
export interface Mounted {
  node: RenderNode;
  element: HTMLElement;
  content?: HTMLElement | SVGElement;
  childHost: HTMLElement;
  children: Mounted[];
  adapter?: DomAdapter;
  controller: AbortController;
  composing: boolean;
  focused: boolean;
  pressed: boolean;
  prior: string;
  style: LayoutStyle;
  parent?: Mounted;
  extra: Record<string, any>;
}
const deniedImageLoader: RemoteImageLoader = async () => {
  throw new Error('Image unavailable');
};
let labelSequence = 0;
export class RemoteSurface implements Attachment {
  readonly element: HTMLElement;
  private readonly styleElement: HTMLStyleElement;
  private readonly mounted = new Map<string, Mounted>();
  private readonly adapterElements = new WeakMap<Element, Mounted>();
  private containerSize = { width: -1, height: -1 };
  private readonly resize: ResizeObserver;
  private readonly media = matchMedia('(prefers-color-scheme: dark)');
  private readonly reducedMedia = matchMedia('(prefers-reduced-motion: reduce)');
  private readonly controller = new AbortController();
  private release?: () => void;
  private root?: Mounted;
  private frame = 0;
  private layingOut = false;
  private disposed = false;
  private readonly mounts = new MountPlan();
  private rendering = false;
  private readonly motion = new MotionCoordinator(
    () => this.layout(),
    () => this.primitiveHost.refresh(),
  );
  private refreshFrame = 0;
  private viewportRefresh = false;
  private stateRefresh = false;
  private interactionRevision = 0;
  private environment: unknown[] = [];
  private tableStructure = '';
  private labelStructure = '';
  private activationTarget?: HTMLElement;
  private readonly primitiveHost: PrimitiveHost = {
    dispatch: (value, event, payload) => this.dispatch(value, event, payload),
    requestLayout: () => this.requestLayout(),
    focusOrigin: () => this.activationTarget ?? document.activeElement,
    viewportChanged: () => {
      this.viewportRefresh = true;
      this.scheduleRefresh();
    },
    refresh: () => {
      this.stateRefresh = true;
      this.scheduleRefresh();
    },
    find: (id) => this.mounted.get(id),
  };
  private readonly hosts = new Map<symbol, ComponentHost>();
  private scheduleRefresh() {
    if (!this.disposed && !this.refreshFrame)
      this.refreshFrame = requestAnimationFrame(() => {
        this.refreshFrame = 0;
        this.render(this.options.session.graph, !this.stateRefresh);
      });
  }
  private interaction(value: Mounted, kind: 'focused' | 'pressed', active: boolean) {
    if (value[kind] === active) return;
    value[kind] = active;
    const revision = ++this.interactionRevision;
    for (let ancestor: Mounted | undefined = value; ancestor; ancestor = ancestor.parent)
      ancestor.extra.interactionRevision = revision;
    this.primitiveHost.refresh();
  }
  private geometryRevision = 0;
  private readonly sharedLayout = new DomLayout(this.motion, () => this.rendering);
  constructor(
    readonly container: HTMLElement,
    readonly options: MountOptions,
  ) {
    if (options.tokens) options.tokens = validateTheme(options.tokens);
    this.element = document.createElement('div');
    this.element.className = 'relo-surface';
    this.element.dir = options.direction ?? 'ltr';
    this.styleElement = document.createElement('style');
    this.styleElement.textContent = surfaceCSS + inputCSS + rangeCSS + presentationCSS + imageCSS;
    container.append(this.styleElement, this.element);
    this.resize = new ResizeObserver((entries) => {
      for (const entry of entries) {
        if (entry.target === container) {
          if (
            container.clientWidth !== this.containerSize.width ||
            (options.sizing === 'viewport' && container.clientHeight !== this.containerSize.height)
          )
            this.requestLayout();
        } else {
          const value = this.adapterElements.get(entry.target);
          const box = entry.borderBoxSize[0];
          // Assigning an adapter's measured frame also fires ResizeObserver.
          // Only an independent intrinsic resize needs another measurement.
          if (
            value &&
            box &&
            (Math.abs(box.inlineSize - parseFloat(value.content!.style.width)) > 0.5 ||
              Math.abs(box.blockSize - parseFloat(value.content!.style.height)) > 0.5)
          )
            this.requestLayout(value);
        }
      }
    });
    this.resize.observe(container);
    this.media.addEventListener('change', () => this.render(options.session.graph), {
      signal: this.controller.signal,
    });
    document.fonts?.addEventListener(
      'loadingdone',
      () => {
        this.requestLayout();
      },
      {
        signal: this.controller.signal,
      },
    );
    document.addEventListener(
      'visibilitychange',
      () => {
        this.motion.setVisible(!document.hidden);
        this.syncImages();
        for (const value of this.mounted.values())
          value.adapter?.setVisible?.(visible(value) && !document.hidden);
      },
      { signal: this.controller.signal },
    );
    try {
      this.release = options.session.attach(this);
    } catch (error) {
      this.dispose();
      throw error;
    }
  }
  setTheme(tokens: RemoteTheme): void {
    this.options.tokens = validateTheme(tokens);
    this.render(this.options.session.graph);
  }
  get dark() {
    return this.options.theme === 'dark' || (this.options.theme !== 'light' && this.media.matches);
  }
  private create(node: RenderNode): Mounted {
    const element = document.createElement('div');
    element.className = 'relo-box';
    element.dataset.reloId = node.id;
    element.dataset.reloType = node.type;
    const value: Mounted = {
      node,
      element,
      childHost: element,
      children: [],
      controller: new AbortController(),
      composing: false,
      focused: false,
      pressed: false,
      prior: '',
      style: layoutStyle(node.classes),
      extra: {},
    };
    this.mounted.set(node.id, value);
    const registration = this.options.session.components.get(node.type);
    if (registration) {
      const requirement = registration.definition.host;
      let host: unknown;
      if (requirement) {
        if (this.options.componentHosts?.has(requirement.key))
          host = this.options.componentHosts.get(requirement.key);
        else {
          if (!this.hosts.has(requirement.key))
            this.hosts.set(requirement.key, requirement.create());
          host = this.hosts.get(requirement.key)!.context;
        }
      }
      const context: ComponentContext = {
        host,
        report: (error) => this.options.session.report(error),
        signal: value.controller.signal,
        requestLayout: () => this.requestLayout(value),
        emit: (event, payload = {}) => {
          if (!registration.events.has(event)) {
            this.options.session.report(new Error('Undeclared component event'));
            return;
          }
          this.dispatch(value, event, payload);
        },
      };
      value.adapter = registration.definition.create(context) as DomAdapter;
      if (!(value.adapter.element instanceof HTMLElement))
        fail('DOM adapters must supply an HTMLElement');
      value.content = value.adapter.element;
      element.append(value.content);
      if (registration.maximumChildren) {
        if (!value.adapter.childrenHost) fail('Child-hosting adapters must supply childrenHost');
        value.childHost = value.adapter.childrenHost;
      }
      this.resize.observe(value.content);
      this.adapterElements.set(value.content, value);
    } else {
      const advanced = initializeAdvanced(value, this.primitiveHost);
      if (!advanced)
        switch (node.type) {
          case 'Text':
            value.content = document.createElement('span');
            break;
          case 'Button':
            value.content = document.createElement('button');
            (value.content as HTMLButtonElement).type = 'button';
            break;
          case 'Pressable':
            // A Pressable may contain other controls. A native button would
            // flatten their semantics and create invalid nested buttons.
            value.content = document.createElement('div');
            value.content.setAttribute('role', 'button');
            value.content.tabIndex = 0;
            value.childHost = value.content;
            break;
          case 'TextField':
            value.content = document.createElement('input');
            break;
          case 'TextArea':
            value.content = document.createElement('textarea');
            break;
          case 'Toggle':
            value.content = document.createElement('input');
            (value.content as HTMLInputElement).type = 'checkbox';
            break;
          case 'Progress':
            value.content = document.createElement('progress');
            break;
          case 'Image':
            value.content = document.createElement('img');
            break;
          case 'Icon':
            value.content = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
            break;
          case 'Scroll':
            value.content = document.createElement('div');
            value.content.className = 'relo-scroll';
            value.childHost = value.content;
            break;
        }
      if (value.content && !advanced) {
        value.content.classList.add('relo-control');
        element.append(value.content);
      }
      initializeInput(value);
      // These child hosts cover the outer box; authored insets belong to that
      // box. Establish the reset before recording geometry, not during layout.
      if (node.type === 'Pressable' || node.type === 'Checkable')
        value.content!.style.padding = '0';
      if (node.type === 'Image')
        value.extra.image = new MountedImage(value, (success) =>
          this.dispatch(value, 'load', { success }),
        );
      if (!advanced) this.listen(value);
    }
    element.addEventListener(
      'focusin',
      () => {
        this.interaction(value, 'focused', true);
      },
      { signal: value.controller.signal },
    );
    element.addEventListener(
      'focusout',
      () => {
        this.interaction(value, 'focused', false);
      },
      { signal: value.controller.signal },
    );
    element.addEventListener(
      'pointerdown',
      () => {
        this.interaction(value, 'pressed', true);
      },
      { signal: value.controller.signal },
    );
    for (const event of ['pointerup', 'pointercancel', 'pointerleave'])
      element.addEventListener(
        event,
        () => {
          this.interaction(value, 'pressed', false);
        },
        { signal: value.controller.signal },
      );
    return value;
  }
  private listen(value: Mounted): void {
    const { content, node } = value;
    if (!content) return;
    const on = (name: string, handler: EventListener) =>
      content.addEventListener(name, handler, { signal: value.controller.signal });
    if (node.type === 'Button' || node.type === 'Pressable')
      content.setAttribute('data-relo-activation', '');
    if (node.type === 'Button' || node.type === 'Pressable')
      on('click', (event) => {
        const target = event.target as Element;
        if (
          target.closest(
            '[data-relo-activation],button,input,textarea,select,a,[role="checkbox"],[role="slider"]',
          ) !== content
        )
          return;
        activate(value, this.primitiveHost);
      });
    if (node.type === 'Pressable') {
      on('keydown', (event) => {
        const key = event as KeyboardEvent;
        if (event.target !== content || (key.key !== 'Enter' && key.key !== ' ')) return;
        key.preventDefault();
        if (key.key === 'Enter' && !key.repeat) activate(value, this.primitiveHost);
      });
      on('keyup', (event) => {
        const key = event as KeyboardEvent;
        if (event.target === content && key.key === ' ') {
          key.preventDefault();
          activate(value, this.primitiveHost);
        }
      });
    }
    if (node.type === 'Toggle')
      on('change', () =>
        this.dispatch(value, 'change', { value: (content as HTMLInputElement).checked }),
      );
    if (node.type === 'TextField' || node.type === 'TextArea') {
      on('compositionstart', () => {
        value.composing = true;
        value.extra.committedText = (content as HTMLInputElement).value;
      });
      on('compositionend', () => {
        value.composing = false;
        const text = (content as HTMLInputElement).value;
        if (text !== value.extra.committedText) this.dispatch(value, 'change', { value: text });
        value.extra.compositionText = text;
      });
      on('input', (event) => {
        const text = (content as HTMLInputElement).value;
        if (value.extra.compositionText === text) {
          delete value.extra.compositionText;
          return;
        }
        delete value.extra.compositionText;
        if (!value.composing && !(event as InputEvent).isComposing)
          this.dispatch(value, 'change', { value: text });
      });
      if (node.type === 'TextField')
        on('keydown', (event) => {
          const key = event as KeyboardEvent;
          if (key.key === 'Enter' && !key.isComposing && !value.composing)
            this.dispatch(value, 'submit', { value: (content as HTMLInputElement).value });
        });
    }
    if (node.type === 'Scroll') initializeScroll(value, this.primitiveHost);
  }
  private dispatch(value: Mounted, event: string, payload: JsonValue = {}) {
    if (
      this.disposed ||
      value.controller.signal.aborted ||
      this.mounted.get(value.node.id) !== value ||
      !visible(value) ||
      value.node.props.enabled === false ||
      !value.element.isConnected
    )
      return;
    for (
      let parent = value.element.parentElement;
      parent && parent !== this.element;
      parent = parent.parentElement
    )
      if (parent.hidden || parent.getAttribute('aria-disabled') === 'true') return;
    const previous = this.activationTarget;
    if (event === 'press')
      this.activationTarget = value.content instanceof HTMLElement ? value.content : value.element;
    try {
      this.options.session.dispatch(value.node.id, event, payload);
    } finally {
      this.activationTarget = previous;
    }
  }
  render(graph: RenderNode, viewportOnly = false): void {
    if (this.disposed) return;
    const geometryBefore = this.geometryRevision;
    // A graph commit already includes pending focus/pressed and viewport changes.
    cancelAnimationFrame(this.refreshFrame);
    this.refreshFrame = 0;
    const viewportRefresh = this.viewportRefresh || viewportOnly;
    this.viewportRefresh = this.stateRefresh = false;
    const environment = [
      this.options.tokens,
      this.dark,
      this.options.session.motionPolicy,
      this.options.session.motionEpoch,
      this.reducedMedia.matches,
      this.element.dir,
    ];
    const environmentChanged = environment.some((part, index) => part !== this.environment[index]);
    this.mounts.update(this.options.session, graph, false);
    const replaceMounts = this.mounts.replaced;
    const retired = new Set(this.mounts.retired);
    for (const id of retired) {
      const value = this.mounted.get(id);
      if (value && !replaceMounts && (!value.parent || !retired.has(value.parent.node.id)))
        this.motion.remove(id, this.dark);
    }
    for (const id of retired) {
      const value = this.mounted.get(id);
      if (value) this.destroy(value);
    }
    this.rendering = true;
    this.element.style.colorScheme = this.dark ? 'dark' : 'light';
    const textCaptures = viewportOnly
      ? undefined
      : this.motion.captureText(
          this.mounted.values(),
          this.options.session.motionPolicy,
          this.options.session.motionEpoch,
        );
    this.motion.begin(this.options.session.motionEpoch);
    for (const value of this.mounted.values())
      if (value.node.type === 'Scroll') captureScroll(value);
    const reconcile = (node: RenderNode, parent: HTMLElement, owner?: Mounted): Mounted => {
      let value = this.mounted.get(node.id);
      if (value && value.node.type !== node.type) {
        this.destroy(value);
        value = undefined;
      }
      const priorNode = value?.node;
      const revision = value?.extra.interactionRevision ?? 0;
      const context = [
        owner?.extra.disabled,
        owner?.extra.inheritedClasses,
        owner?.extra.selectionContext,
        owner?.extra.direction,
        owner ? visible(owner) : true,
      ];
      if (
        value &&
        !this.mounts.changed.has(node.id) &&
        !viewportRefresh &&
        !environmentChanged &&
        value.extra.reconciledRevision === revision &&
        value.element.parentElement === parent &&
        context.every((part, index) => part === value!.extra.parentContext?.[index])
      ) {
        return value;
      }
      if (value && node.type === 'List') captureList(value);
      value ??= this.create(node);
      this.motion.beforeUpdate(
        value,
        node.shown && (node.type !== 'Popup' || node.props.value === true),
        this.dark,
      );
      value.extra.retaining = this.motion.isRetaining(node.id);
      value.node = node;
      value.parent = owner;
      value.extra.selectionContext =
        node.type === 'SelectionGroup' ? node.props : owner?.extra.selectionContext;
      value.extra.direction =
        node.type === 'Direction' ? node.props.value : (owner?.extra.direction ?? this.element.dir);
      const wasMaterialized = value.extra.materialized;
      value.extra.materialized = !this.sharedLayout || this.mounts.materialized(node.id);
      value.extra.layoutIdentity = this.mounts.incarnation(node.id);
      if (value.extra.materialized) {
        if (wasMaterialized === false) value.childHost = value.element;
        if (value.element.parentElement !== parent) parent.append(value.element);
      } else {
        // The inert layout wrapper remains logical metadata. Its children use
        // the nearest actual DOM container and Rust composes their offsets.
        value.childHost = parent;
        value.element.remove();
      }
      const beforeGeometry = value.extra.geometryKey;
      const updateKey = [
        node.props,
        node.theme,
        node.classes,
        node.shown,
        node.decoded,
        node.label_target,
        this.options.tokens,
        this.dark,
        this.options.session.motionPolicy,
        this.options.session.motionEpoch,
        this.reducedMedia.matches,
        value.focused,
        value.pressed,
        selected(value),
        visible(value),
        owner?.extra.disabled,
        owner?.extra.inheritedClasses,
        value.extra.direction,
      ];
      value.extra.paintDirty =
        !value.extra.updateKey ||
        updateKey.some((part, index) => part !== value!.extra.updateKey[index]);
      if (value.extra.paintDirty) {
        this.update(value);
        value.extra.updateKey = updateKey;
      }
      if (value.extra.paintDirty || priorNode !== node) {
        const css = value.element.style;
        value.extra.geometryKey = JSON.stringify([
          value.style,
          css.padding,
          css.paddingInlineStart,
          css.paddingInlineEnd,
          css.borderWidth,
          css.font,
          // WebKit can leave the font shorthand empty after longhand updates.
          css.fontSize,
          css.fontFamily,
          css.fontWeight,
          css.fontStyle,
          css.lineHeight,
          css.letterSpacing,
          ['TextField', 'TextArea'].includes(node.type)
            ? css.getPropertyValue('--relo-input-border-width')
            : undefined,
          value.content?.style.font,
          value.content?.style.padding,
          value.extra.direction,
        ]);
        if (beforeGeometry !== value.extra.geometryKey) delete value.extra.insets;
        const geometryProps = { ...node.props };
        delete geometryProps.selected;
        delete geometryProps.enabled;
        // Native editor buffers and controlled values do not determine intrinsic
        // geometry. Labels, validation messages and presentation still do.
        if (
          [
            'Checkable',
            'Toggle',
            'Range',
            'Scrollbar',
            'SelectionGroup',
            'TextField',
            'TextArea',
          ].includes(node.type)
        )
          delete geometryProps.value;
        const contentKey = JSON.stringify([
          geometryProps,
          node.shown,
          node.children.map((child) => child.id),
        ]);
        if (
          value.extra.contentKey !== contentKey ||
          beforeGeometry !== value.extra.geometryKey ||
          node.type === 'List'
        )
          for (let ancestor: Mounted | undefined = value; ancestor; ancestor = ancestor.parent) {
            ancestor.extra.geometryRevision = ++this.geometryRevision;
          }
        value.extra.contentKey = contentKey;
      }
      const previousChildren = value.children;
      let children = node.children;
      if (node.type === 'List') children = listWindow(value);
      value.children = children.map((child) => reconcile(child, value!.childHost, value));
      if (node.type === 'List') {
        const visible = new Set(children.map((child) => child.id));
        for (const child of previousChildren)
          if (!visible.has(child.node.id)) this.destroyBranch(child);
      }
      if (value.extra.materialized) {
        const physical = (children: Mounted[]): Mounted[] =>
          children.flatMap((child) =>
            child.extra.materialized === false ? physical(child.children) : [child],
          );
        physical(value.children).forEach((child, i) => {
          const current = value!.childHost.children[i];
          if (current !== child.element)
            value!.childHost.insertBefore(child.element, current ?? null);
        });
      }
      value.extra.parentContext = context;
      value.extra.reconciledRevision = revision;
      return value;
    };
    this.root = reconcile(graph, this.element);
    // Focus, pressed colors and fixed-size values need paint, not another layout.
    // Keep synchronous sizing when the host changed before ResizeObserver ran.
    if (
      this.geometryRevision !== geometryBefore ||
      environmentChanged ||
      viewportRefresh ||
      this.containerSize.width !== this.container.clientWidth ||
      this.containerSize.height !== this.container.clientHeight
    )
      this.layout();
    if (this.disposed) {
      this.rendering = false;
      return;
    }
    for (const value of this.mounted.values()) {
      if (value.node.type === 'SelectionGroup') {
        const key = [value.node, value.extra.rovingId, value.extra.disabled, visible(value)];
        if (
          !value.extra.selectionKey ||
          key.some((part, index) => part !== value.extra.selectionKey[index])
        ) {
          coordinateSelection(value, this.primitiveHost);
          value.extra.selectionKey = key;
        }
      }
      if (value.node.type === 'Split' && value.children.length === 3) {
        const props = value.node.props,
          vertical = props.orientation === 'vertical',
          separator = value.children[1].element;
        separator.tabIndex = 0;
        separator.setAttribute('role', 'separator');
        separator.setAttribute('aria-label', props.label);
        separator.setAttribute('aria-orientation', vertical ? 'horizontal' : 'vertical');
        separator.setAttribute('aria-valuenow', String(props.value));
        separator.setAttribute('aria-valuemin', String(props.min ?? 10));
        separator.setAttribute('aria-valuemax', String(props.max ?? 90));
        separator.style.touchAction = 'none';
        separator.style.cursor = vertical ? 'row-resize' : 'col-resize';
      }
    }
    const associations = [...this.mounted.values()].filter((value) => value.node.label_target);
    const labelStructure = JSON.stringify(
      associations.map((value) => [value.node.id, value.node.label_target]),
    );
    if (labelStructure !== this.labelStructure) {
      for (const value of this.mounted.values()) value.content?.removeAttribute('aria-labelledby');
      for (const value of associations)
        if (value.content) {
          const target = this.mounted.get(value.node.label_target!)?.content;
          if (target) {
            value.content.id ||= `relo-label-${++labelSequence}`;
            target.setAttribute('aria-labelledby', value.content.id);
          }
        }
      this.labelStructure = labelStructure;
    }
    const structure = (value: Mounted): unknown => [
      value.node.id,
      value.node.props.semantics,
      value.node.props.columns,
      value.node.shown,
      value.children.map(structure),
    ];
    const tableStructure = JSON.stringify(
      [...this.mounted.values()]
        .filter((value) => value.node.props.semantics === 'table')
        .map(structure),
    );
    if (tableStructure !== this.tableStructure) {
      coordinateTables(this.mounted.values());
      this.tableStructure = tableStructure;
    }
    this.motion.finishText(textCaptures, this.mounted.values(), this.options.session.motionPolicy);
    this.motion.commit(
      this.mounted.values(),
      this.options.session.motionPolicy,
      this.dark,
      viewportOnly,
    );
    this.rendering = false;
    if (this.motion.layoutActive) {
      this.layout();
      this.motion.paintAll();
    }
    for (const value of this.mounted.values())
      if (value.node.type === 'Scroll') finishScroll(value, this.primitiveHost);
    this.environment = environment;
  }
  private update(value: Mounted): void {
    const { node, element, content } = value,
      props = node.props;
    value.extra.selected = selected(value);
    value.extra.disabled = props.enabled === false || value.parent?.extra.disabled === true;
    if (!visible(value) && element.contains(document.activeElement)) {
      if (node.type === 'Popup') value.extra.popupFocus = document.activeElement;
      (document.activeElement as HTMLElement | null)?.blur();
    }
    element.hidden = !node.shown && !this.motion.isRetaining(node.id);
    element.inert = !visible(value);
    if (!visible(value)) element.setAttribute('aria-hidden', 'true');
    else element.removeAttribute('aria-hidden');
    if (value.extra.disabled) element.setAttribute('aria-disabled', 'true');
    else element.removeAttribute('aria-disabled');
    value.adapter?.setVisible?.(visible(value) && !document.hidden);
    const inherited = value.parent?.extra.inheritedClasses ?? '';
    const reduced =
      this.options.session.motionPolicy !== 'system' ||
      node.theme.motion !== 'system' ||
      this.reducedMedia.matches;
    value.extra.paintNode = themedNode(node, this.options.tokens ?? {});
    value.extra.dark = this.dark;
    const paintKey = [
      value.extra.paintNode.theme,
      node.classes,
      inherited,
      this.dark,
      value.focused,
      value.pressed,
      reduced,
      value.extra.selected,
      value.extra.disabled,
      !!props.expanded,
      !!props.validationMessage,
      value.extra.direction,
      visible(value),
      this.options.session.motionEpoch,
    ];
    // Text/editor values and accessibility labels still update below. They do
    // not require resetting fonts, borders and padding on the live element.
    if (
      !value.extra.paintKey ||
      paintKey.some((part, index) => part !== value.extra.paintKey[index])
    ) {
      const expanded = paint(
        element,
        content,
        {
          ...value.extra.paintNode,
          props: { ...props, selected: value.extra.selected, enabled: !value.extra.disabled },
          classes: `${inherited} ${node.classes}`,
        },
        this.dark,
        value.focused,
        value.pressed,
        reduced,
      );
      value.style = layoutStyle(expanded);
      value.extra.expanded = expanded;
      value.extra.inheritedClasses = expanded
        .split(/\s+/)
        .filter((token) => token.startsWith('text-') || token.startsWith('font-'))
        .join(' ');
      value.extra.paintKey = paintKey;
    }
    if (node.props.part) element.dataset.reloPart = node.props.part;
    if (node.type === 'Direction') element.dir = props.value;
    const accessible =
      props.semantics && props.semantics !== 'none' ? element : (content ?? element);
    if (props.label !== undefined) accessible.setAttribute('aria-label', props.label);
    else accessible.removeAttribute('aria-label');
    if (props.accessibilityHint || props.description)
      accessible.setAttribute('aria-description', props.description ?? props.accessibilityHint);
    else accessible.removeAttribute('aria-description');
    if (props.semantics && props.semantics !== 'none') {
      accessible.setAttribute(
        'role',
        ({ columnHeader: 'columnheader', rowHeader: 'rowheader' } as Record<string, string>)[
          props.semantics
        ] ?? props.semantics,
      );
      if (props.semantics === 'heading') accessible.setAttribute('aria-level', '2');
    } else if (node.type === 'Text') accessible.removeAttribute('role');
    if (props.validationMessage) {
      accessible.setAttribute('aria-invalid', 'true');
      accessible.setAttribute('aria-description', props.validationMessage);
    } else accessible.removeAttribute('aria-invalid');
    if (content && 'disabled' in content)
      (content as HTMLInputElement).disabled = value.extra.disabled;
    if (value.adapter) {
      value.adapter.update(node.decoded);
      return;
    }
    updateInput(value);
    updateAdvanced(value, this.primitiveHost);
    switch (node.type) {
      case 'Text':
        if (content!.textContent !== props.text) content!.textContent = props.text;
        (content as HTMLElement).style.whiteSpace = 'pre-wrap';
        if (props.live) content!.setAttribute('aria-live', props.live);
        if (props.maxLines) {
          Object.assign(content!.style, {
            display: '-webkit-box',
            webkitBoxOrient: 'vertical',
            webkitLineClamp: String(props.maxLines),
            overflow: 'hidden',
          });
        } else
          Object.assign(content!.style, {
            display: 'block',
            webkitBoxOrient: '',
            webkitLineClamp: '',
            overflow: 'visible',
          });
        break;
      case 'Button':
        if (content!.textContent !== props.title) content!.textContent = props.title;
        break;
      case 'Pressable':
        content!.setAttribute('role', props.role ?? 'button');
        content!.setAttribute('aria-disabled', String(value.extra.disabled));
        (content as HTMLElement).tabIndex = value.extra.disabled ? -1 : 0;
        if (props.selected !== undefined)
          content!.setAttribute('aria-selected', String(props.selected));
        if (props.expanded !== undefined)
          content!.setAttribute('aria-expanded', String(props.expanded));
        break;
      case 'TextField':
      case 'TextArea': {
        const input = content as HTMLInputElement;
        if (!value.composing && input.value !== (props.value ?? '')) {
          const start = input.selectionStart,
            end = input.selectionEnd,
            direction = input.selectionDirection;
          input.value = props.value ?? '';
          if (document.activeElement === input && start !== null && end !== null)
            try {
              input.setSelectionRange(
                Math.min(start, input.value.length),
                Math.min(end, input.value.length),
                direction ?? undefined,
              );
            } catch {}
        }
        input.placeholder = props.placeholder ?? '';
        input.setAttribute(
          'autocomplete',
          (
            { newPassword: 'new-password', oneTimeCode: 'one-time-code', none: 'off' } as Record<
              string,
              string
            >
          )[props.contentType] ??
            props.contentType ??
            'off',
        );
        input.inputMode =
          (
            { number: 'numeric', decimal: 'decimal', phone: 'tel', email: 'email' } as Record<
              string,
              string
            >
          )[props.keyboard] ?? 'text';
        if (node.type === 'TextField') input.type = props.secure ? 'password' : 'text';
        input.spellcheck = props.autocorrect !== false;
        break;
      }
      case 'Toggle': {
        const input = content as HTMLInputElement;
        input.checked = props.value ?? false;
        input.setAttribute('role', 'switch');
        break;
      }
      case 'Progress':
        content!.removeAttribute('value');
        break;
      case 'Image': {
        const image = content as HTMLImageElement;
        image.alt = '';
        image.setAttribute('aria-hidden', 'true');
        element.setAttribute('role', 'img');
        if (!props.label) element.setAttribute('aria-hidden', 'true');
        else {
          element.removeAttribute('aria-hidden');
          element.setAttribute('aria-label', props.label);
        }
        image.style.objectFit = props.fit === 'cover' ? 'cover' : 'contain';
        value.extra.imageSource = new URL(
          props.source ?? '',
          this.options.imageBaseUrl ?? document.baseURI,
        ).href;
        break;
      }
      case 'Icon':
        this.icon(value);
        break;
      case 'Divider':
        if (props.decorative === false) {
          element.setAttribute('role', 'separator');
          element.setAttribute('aria-orientation', props.orientation ?? 'horizontal');
          element.removeAttribute('aria-hidden');
        } else {
          element.removeAttribute('role');
          element.setAttribute('aria-hidden', 'true');
        }
        element.style.backgroundColor = color(node, 'separator', this.dark);
        break;
      case 'Scroll':
        (content as HTMLElement).style.overflowX = props.axis === 'horizontal' ? 'auto' : 'hidden';
        (content as HTMLElement).style.overflowY = props.axis === 'horizontal' ? 'hidden' : 'auto';
        // A carousel contains horizontal overscroll, while vertical wheels keep
        // scrolling its enclosing page instead of getting trapped over tiles.
        (content as HTMLElement).style.overscrollBehaviorX =
          props.axis === 'horizontal' ? 'contain' : 'auto';
        (content as HTMLElement).style.overscrollBehaviorY =
          props.axis === 'horizontal' ? 'auto' : 'contain';
        break;
    }
  }
  private icon(value: Mounted) {
    const svg = value.content as SVGSVGElement,
      props = value.node.props;
    svg.setAttribute('viewBox', (props.viewBox ?? [0, 0, 24, 24]).join(' '));
    svg.setAttribute('aria-hidden', String(!props.label));
    if (value.node.geometry) {
      let path = svg.firstChild as SVGPathElement | null;
      if (!path || path.nodeName !== 'path') {
        svg.replaceChildren();
        path = document.createElementNS(svg.namespaceURI, 'path') as SVGPathElement;
        svg.append(path);
      }
      path.setAttribute(
        'd',
        value.node.geometry
          .map((command) => `${command.kind}${command.values.join(' ')}`)
          .join(' '),
      );
      path.setAttribute('fill', props.paint === 'fill' ? 'currentColor' : 'none');
      path.setAttribute('stroke', props.paint === 'fill' ? 'none' : 'currentColor');
      path.setAttribute('stroke-width', String(props.strokeWidth ?? 2));
      path.setAttribute('stroke-linecap', props.lineCap ?? 'round');
      path.setAttribute('stroke-linejoin', props.lineJoin ?? 'round');
      path.setAttribute('fill-rule', props.fillRule ?? 'nonzero');
    } else {
      let path = svg.firstChild as SVGPathElement | null;
      if (!path || path.nodeName !== 'path') {
        svg.replaceChildren();
        path = document.createElementNS(svg.namespaceURI, 'path') as SVGPathElement;
        svg.append(path);
      }
      path.setAttribute('d', namedIcons[props.name] ?? '');
      path.setAttribute('stroke', 'currentColor');
      path.setAttribute('stroke-width', '2');
      path.setAttribute('stroke-linecap', 'round');
      path.setAttribute('stroke-linejoin', 'round');
      path.setAttribute('fill', props.name === 'heart.fill' ? 'currentColor' : 'none');
    }
  }
  private syncImages(): void {
    for (const value of this.mounted.values())
      if (value.extra.image) {
        const image = value.content as HTMLImageElement,
          url = new URL(value.extra.imageSource);
        const allowed =
          ['http:', 'https:'].includes(url.protocol) &&
          (!this.options.imageAllowed || this.options.imageAllowed(url));
        value.extra.image.update(
          value.extra.imageSource,
          allowed
            ? (this.options.imageLoader ?? DefaultImageLoader.shared.load)
            : deniedImageLoader,
          parseFloat(image.style.width) || 0,
          parseFloat(image.style.height) || 0,
          visible(value) && !document.hidden,
        );
      }
  }
  requestLayout(value?: Mounted): void {
    if (value) {
      delete value.extra.insets;
      for (let ancestor: Mounted | undefined = value; ancestor; ancestor = ancestor.parent) {
        ancestor.extra.geometryRevision = ++this.geometryRevision;
      }
    } else this.clearMeasurements();
    if (!this.disposed && !this.frame)
      this.frame = requestAnimationFrame(() => {
        this.frame = 0;
        this.layout();
      });
  }
  private clearMeasurements(): void {
    this.sharedLayout?.invalidate();
    for (const value of this.mounted.values()) delete value.extra.insets;
  }
  private layout(): void {
    if (!this.root || this.layingOut || this.disposed) return;
    this.layingOut = true;
    try {
      for (const value of this.mounted.values())
        if (value.node.type === 'List' && !value.extra.listAnchor) captureList(value);
      const width = this.container.clientWidth;
      const height = this.options.sizing === 'viewport' ? this.container.clientHeight : undefined;
      this.containerSize = { width, height: this.container.clientHeight };
      const size = this.sharedLayout.layout(this.root, width, height);
      if (this.disposed || !this.root) return;
      this.element.style.width = `${width}px`;
      this.element.style.height = `${height ?? size.height}px`;
      this.root.element.style.left = '0px';
      this.root.element.style.top = '0px';
      for (const value of this.mounted.values()) {
        if (value.node.type !== 'List') continue;
        // Correct content shifts, preserving native scroll movement during layout.
        const delta = value.extra.listPendingDelta ?? 0;
        if (Math.abs(delta) > 0.01) (value.content as HTMLElement).scrollTop += delta;
        delete value.extra.listPendingDelta;
        delete value.extra.listAnchor;
      }
      for (const value of this.mounted.values())
        if (value.node.type === 'Popup') positionPresentation(value, this.primitiveHost);
      this.syncImages();
      for (const value of this.mounted.values())
        value.adapter?.layout?.({
          width: value.element.offsetWidth,
          height: value.element.offsetHeight,
        });
    } finally {
      this.layingOut = false;
    }
  }
  async command(
    id: string,
    name: string,
    payload: JsonValue,
    signal: AbortSignal,
  ): Promise<unknown> {
    const value = this.mounted.get(id);
    if (!value || !visible(value) || !value.element.isConnected || value.extra.disabled)
      fail('Ref is not attached, visible and enabled', 'missingRef');
    if (value.adapter)
      return this.options.session.componentCommand(
        id,
        name,
        value.adapter,
        payload,
        AbortSignal.any([signal, value.controller.signal]),
      );
    const content = value.content as HTMLElement | undefined;
    if (name === 'focus') {
      content?.focus();
      return {};
    }
    if (name === 'blur') {
      content?.blur();
      return {};
    }
    if (name === 'scrollTo' && value.node.type === 'Scroll') {
      scrollCommand(value, payload);
      return {};
    }
    fail('Command unavailable', 'missingRef');
  }
  private destroy(value: Mounted) {
    if (value.controller.signal.aborted) return;
    value.controller.abort();
    if (value.content) {
      this.resize.unobserve(value.content);
      this.adapterElements.delete(value.content);
    }
    value.adapter?.dispose();
    if (value.content instanceof HTMLImageElement) value.content.removeAttribute('src');
    value.element.remove();
    this.mounted.delete(value.node.id);
  }
  private destroyBranch(value: Mounted) {
    if (this.mounted.get(value.node.id) !== value) return;
    value.children.forEach((child) => this.destroyBranch(child));
    this.motion.forget(value.node.id);
    this.destroy(value);
  }
  detach(): void {
    const release = this.release;
    this.release = undefined;
    release?.();
  }
  dispose(): void {
    if (this.disposed) return;
    this.disposed = true;
    this.clearMeasurements();
    this.detach();
    this.controller.abort();
    this.resize.disconnect();
    cancelAnimationFrame(this.frame);
    for (const value of [...this.mounted.values()]) this.destroy(value);
    this.root = undefined;
    for (const host of this.hosts.values()) host.dispose();
    this.hosts.clear();
    this.motion.dispose();
    this.sharedLayout?.dispose();
    this.mounts.dispose();
    cancelAnimationFrame(this.refreshFrame);
    this.styleElement.remove();
    this.element.remove();
  }
}
