import { getEngine } from './engine.js';
import { RemoteDocument } from './document.js';
import { type ReloRuntime } from './runtime.js';
import {
  type ComponentRegistration,
  type HostBinding,
  type RemoteNavigation,
} from './contracts.js';
import { NativePropError, validate, type PropValue } from './schema.js';
import {
  ActionError,
  asError,
  call,
  fail,
  record,
  snapshot,
  type JsonRecord,
  type JsonValue,
} from './value.js';

export interface RenderNode {
  id: string;
  type: string;
  props: Record<string, any>;
  classes: string;
  shown: boolean;
  children: RenderNode[];
  ref: string | null;
  theme: Record<string, any>;
  geometry?: { kind: string; values: number[] }[] | null;
  presentation_anchor?: string | null;
  label_target?: string | null;
  observed_events?: string[];
  decoded?: any;
}
type EncodedNode = { reuse: string } | (Omit<RenderNode, 'children'> & { children: EncodedNode[] });
interface Candidate {
  graph: EncodedNode;
  themes?: RenderNode['theme'][];
  native_inputs: Record<string, Record<string, PropValue>>;
  native_sources?: Record<
    string,
    {
      location: string;
      attributes: Record<string, { start: number; end: number; line: number; column: number }>;
    }
  >;
  token?: string;
}
interface Effect {
  id: string;
  owner: string;
  kind: string;
  name: string;
  target: string | null;
  payload: JsonValue;
  timeout_ms: number;
}
interface Turn {
  candidate: Candidate | null;
  effects: Effect[];
  outputs: { name: string; payload: JsonValue }[];
  errors: { code: string; message: string; location?: string }[];
  cancelled: string[];
}
export interface Attachment {
  render(graph: RenderNode): void;
  command(
    id: string,
    name: string,
    payload: JsonValue,
    signal: AbortSignal,
  ): unknown | Promise<unknown>;
  dispose(): void;
}
let ownerCounter = 0;
export class RemoteSession {
  private readonly engine: InstanceType<ReturnType<typeof getEngine>['WasmSession']>;
  readonly components: ReadonlyMap<string, ComponentRegistration<any, any>>;
  private readonly actions: ReloRuntime['actions'];
  private readonly bindings: Map<string, HostBinding<any>>;
  private readonly navigation?: RemoteNavigation;
  private readonly supported?: ReadonlySet<string>;
  private readonly unsubscribers: (() => void)[] = [];
  private readonly errors = new Set<(error: ActionError) => void>();
  private readonly events = new Set<(name: string, payload: JsonValue) => void>();
  private readonly observers = new Set<(graph: RenderNode) => void>();
  private readonly effects = new Map<
    string,
    { controller: AbortController; timer: ReturnType<typeof setTimeout> }
  >();
  private readonly deferred: (() => void)[] = [];
  private processing = false;
  private writingBinding = false;
  private attachment?: Attachment;
  private readonly owner = `web-surface-${++ownerCounter}`;
  private nativeInputs: Candidate['native_inputs'] = {};
  private readonly themes = new Map<string, RenderNode['theme']>();
  private themeBytes = 0;
  graph!: RenderNode;
  data: JsonRecord;
  isClosed = false;
  motionEpoch = 0;
  private policy: ReloRuntime['motionPolicy'] = 'system';
  private published?: { graph: RenderNode; epoch: number; policy: ReloRuntime['motionPolicy'] };
  get motionPolicy(): ReloRuntime['motionPolicy'] {
    return this.policy;
  }
  set motionPolicy(value: ReloRuntime['motionPolicy']) {
    if (!['system', 'reduced', 'off'].includes(value)) fail('Invalid motion policy');
    if (this.policy === value) return;
    this.policy = value;
    if (this.graph) this.mutate(() => this.publish());
  }
  constructor(
    runtime: ReloRuntime,
    public document: RemoteDocument,
  ) {
    this.components = new Map(
      [...runtime.components].map(([name, value]) => [name, value.snapshot()]),
    );
    this.actions = new Map(runtime.actions);
    this.bindings = new Map(runtime.bindings);
    this.navigation = runtime.navigation;
    this.policy = runtime.motionPolicy;
    this.supported = runtime.supportedBuiltins;
    this.data = document.data;
    const requirements = JSON.parse(call(() => getEngine().requirements(document.envelope)));
    const registrations = {
      components: Object.fromEntries(
        [...this.components].map(([name, value]) => [
          name,
          {
            events: [...value.events],
            commands: [...value.commands.keys()],
            maximum_children: value.maximumChildren,
          },
        ]),
      ),
      actions: [...this.actions.keys()],
      bindings: [...this.bindings.keys()],
      navigation: !!this.navigation,
      unsupported_routes: requirements.routes.filter(
        (route: string) => this.navigation?.supports?.(route) === false,
      ),
    };
    this.engine = call(
      () =>
        new (getEngine().WasmSession)(
          document.envelope,
          JSON.stringify(registrations),
          JSON.stringify(this.host()),
        ),
    );
    try {
      const candidate = JSON.parse(this.engine.snapshot());
      this.acceptGraph(this.decode(candidate));
      this.nativeInputs = candidate.native_inputs;
      this.published = { graph: this.graph, epoch: this.motionEpoch, policy: this.policy };
    } catch (error) {
      this.engine.shutdown();
      this.engine.free();
      throw error;
    }
    for (const binding of this.bindings.values())
      this.unsubscribers.push(
        binding.subscribe(() => {
          if (!this.isClosed && !this.writingBinding)
            this.mutate(() => this.accept(this.engine.update_host(JSON.stringify(this.host()))));
        }),
      );
  }
  private host(): JsonRecord {
    return record(
      Object.fromEntries([...this.bindings].map(([name, value]) => [name, value.value])),
    );
  }
  /** @internal Renderer journal over the accepted immutable Rust graph. */
  prepareMount(
    tree: InstanceType<ReturnType<typeof getEngine>['WasmMountTree']>,
    root: string,
    replace: boolean,
  ): number {
    this.open();
    return call(() => this.engine.prepare_mount(tree, root, replace));
  }
  private open() {
    if (this.isClosed) fail('Session is closed', 'closedSession');
  }
  private readonly graphIndex = new Map<string, RenderNode>();
  /** Install only accepted paths; reuse references never traverse their descendants. */
  private acceptGraph(next: RenderNode): void {
    const retire = (node: RenderNode) => {
      this.graphIndex.delete(node.id);
      node.children.forEach(retire);
    };
    const visit = (node: RenderNode) => {
      const old = this.graphIndex.get(node.id);
      if (old === node) return;
      if (old) {
        const children = new Set(node.children.map((child) => child.id));
        old.children.filter((child) => !children.has(child.id)).forEach(retire);
      }
      this.graphIndex.set(node.id, node);
      node.children.forEach(visit);
    };
    if (this.graph && this.graph.id !== next.id) retire(this.graph);
    visit(next);
    this.graph = next;
  }
  private decode(candidate: Candidate): RenderNode {
    const old = this.graphIndex;
    const internTheme = (value: RenderNode['theme']) => {
      const themeKey = JSON.stringify(value);
      const theme = this.themes.get(themeKey);
      if (theme) return theme;
      else if (themeKey.length <= 256_000) {
        while (
          this.themes.size &&
          (this.themes.size >= 16 || this.themeBytes + themeKey.length * 2 > 1_048_576)
        ) {
          const oldest = this.themes.keys().next().value!;
          this.themeBytes -= oldest.length * 2;
          this.themes.delete(oldest);
        }
        this.themes.set(themeKey, value);
        this.themeBytes += themeKey.length * 2;
      }
      return value;
    };
    const themes = candidate.themes?.map(internTheme);
    const visit = (encoded: EncodedNode): RenderNode => {
      if ('reuse' in encoded) {
        const prior = old.get(encoded.reuse);
        if (!prior) fail('Unknown retained graph node');
        return prior;
      }
      const node: RenderNode = { ...encoded, children: [] };
      const prior = old.get(node.id);
      node.theme = typeof node.theme === 'number' ? themes![node.theme] : internTheme(node.theme);
      if (prior && JSON.stringify(prior.props) === JSON.stringify(node.props))
        node.props = prior.props;
      const registration = this.components.get(node.type);
      if (registration) {
        const inputs = candidate.native_inputs[node.id];
        try {
          node.decoded =
            JSON.stringify(inputs) === JSON.stringify(this.nativeInputs[node.id]) &&
            old.has(node.id)
              ? old.get(node.id)!.decoded
              : registration.definition.props.decode(inputs);
        } catch (error) {
          const diagnostic = asError(error),
            source = candidate.native_sources?.[node.id];
          const prop = error instanceof NativePropError ? error.prop : undefined;
          const span = prop
            ? (source?.attributes[`bind-${prop}`] ?? source?.attributes[prop])
            : undefined;
          const location = span
            ? `line ${span.line}, column ${span.column}, attribute ${prop}, bytes ${span.start}..${span.end}`
            : source?.location;
          throw new ActionError(
            diagnostic.code,
            `${node.type}: ${diagnostic.message}`,
            location ?? diagnostic.location,
          );
        }
      } else if (this.supported && !this.supported.has(node.type))
        fail(`Web renderer does not support ${node.type}`, 'unsupportedComponent');
      node.children = encoded.children.map(visit);
      if (
        prior &&
        prior.type === node.type &&
        prior.props === node.props &&
        prior.theme === node.theme &&
        prior.classes === node.classes &&
        prior.shown === node.shown &&
        prior.ref === node.ref &&
        prior.decoded === node.decoded &&
        prior.presentation_anchor === node.presentation_anchor &&
        prior.label_target === node.label_target &&
        JSON.stringify(prior.geometry) === JSON.stringify(node.geometry) &&
        JSON.stringify(prior.observed_events) === JSON.stringify(node.observed_events) &&
        prior.children.length === node.children.length &&
        node.children.every((child, index) => child === prior.children[index])
      )
        return prior;
      return node;
    };
    return visit(candidate.graph);
  }
  private mutate(operation: () => void): void {
    this.open();
    if (this.processing) {
      if (this.deferred.length >= 64) fail('Deferred mutation limit', 'limitExceeded');
      this.deferred.push(operation);
      return;
    }
    this.processing = true;
    try {
      operation();
      for (let i = 0; this.deferred.length && !this.isClosed; i++) {
        if (i >= 64) {
          this.deferred.length = 0;
          fail('Deferred mutation limit', 'limitExceeded');
        }
        this.deferred.shift()!();
      }
    } finally {
      this.processing = false;
    }
  }
  private publish(): void {
    if (
      this.published?.graph === this.graph &&
      this.published.epoch === this.motionEpoch &&
      this.published.policy === this.policy
    )
      return;
    this.published = { graph: this.graph, epoch: this.motionEpoch, policy: this.policy };
    for (const observer of [...this.observers]) {
      if (this.isClosed) break;
      try {
        observer(this.graph);
      } catch (error) {
        this.report(error);
      }
    }
    if (!this.isClosed && this.attachment) {
      try {
        this.attachment.render(this.graph);
      } catch (error) {
        this.report(error);
      }
    }
  }
  private cancel(id: string): void {
    const effect = this.effects.get(id);
    if (effect) {
      this.effects.delete(id);
      clearTimeout(effect.timer);
      effect.controller.abort();
    }
  }
  private accept(raw: string): void {
    let turn: Turn = JSON.parse(raw);
    let pendingEffects: Effect[] = [];
    const pendingOutputs: Turn['outputs'] = [];
    for (let count = 0; !this.isClosed; count++) {
      if (count >= 128) fail('Graph checkpoint limit', 'limitExceeded');
      // A turn may offer effects/events alongside a candidate. Keep them until
      // checkpoints settle; replacing the turn with commit() must not lose them.
      pendingEffects.push(...turn.effects);
      pendingOutputs.push(...turn.outputs);
      pendingEffects = pendingEffects.filter((effect) => !turn.cancelled.includes(effect.id));
      turn.cancelled.forEach((id) => this.cancel(id));
      turn.errors.forEach((error) =>
        this.report(new ActionError(error.code, error.message, error.location)),
      );
      if (this.isClosed) return;
      if (turn.candidate) {
        const candidate = turn.candidate;
        let graph: RenderNode;
        try {
          graph = this.decode(candidate);
        } catch (error) {
          this.report(error);
          if (this.isClosed) return;
          turn = JSON.parse(this.engine.abort());
          continue;
        }
        if (this.isClosed) return;
        turn = JSON.parse(call(() => this.engine.commit(candidate.token!)));
        this.acceptGraph(graph);
        this.nativeInputs = candidate.native_inputs;
        this.publish();
        continue;
      }
      for (const output of pendingOutputs)
        for (const listener of [...this.events]) {
          if (!this.isClosed) {
            try {
              listener(output.name, snapshot(output.payload));
            } catch (error) {
              this.report(error);
            }
          }
        }
      pendingEffects.forEach((effect) => {
        if (!this.isClosed) this.execute(effect);
      });
      return;
    }
  }
  private execute(effect: Effect): void {
    if (this.effects.has(effect.id)) return;
    const controller = new AbortController();
    const timer = setTimeout(() => {
      if (this.isClosed || !this.effects.has(effect.id)) return;
      this.cancel(effect.id);
      this.safe(() => this.accept(this.engine.timeout(effect.id)));
    }, effect.timeout_ms);
    this.effects.set(effect.id, { controller, timer });
    const context = { signal: controller.signal };
    Promise.resolve()
      .then(async () => {
        context.signal.throwIfAborted();
        switch (effect.kind) {
          case 'call': {
            const action = this.actions.get(effect.name);
            if (!action) fail('Action unavailable', 'unavailable');
            return action(effect.payload, context);
          }
          case 'command': {
            if (!this.attachment || !effect.target) fail('Surface detached', 'missingRef');
            return (
              (await this.attachment.command(
                effect.target,
                effect.name,
                effect.payload,
                context.signal,
              )) ?? {}
            );
          }
          case 'binding': {
            const binding = this.bindings.get(effect.name);
            if (!binding) fail('Binding unavailable');
            this.writingBinding = true;
            try {
              binding.write(effect.payload);
            } finally {
              this.writingBinding = false;
            }
            return {};
          }
          case 'navigate':
          case 'present':
            if (!this.navigation || this.navigation.supports?.(effect.name) === false)
              fail('Route unavailable', 'routeUnavailable');
            await this.navigation.open(
              {
                route: effect.name,
                payload: effect.payload,
                presentation: effect.kind === 'present' ? 'modal' : 'push',
              },
              context,
            );
            return {};
          case 'dismiss':
            if (!this.navigation) fail('Route unavailable', 'routeUnavailable');
            await this.navigation.close(context);
            return {};
          default:
            fail('Unknown effect');
        }
      })
      .then(
        (result) => {
          try {
            this.finish(effect, { result: snapshot(result) });
          } catch (error) {
            this.finish(effect, { error: this.errorValue(error) });
          }
        },
        (error) => this.finish(effect, { error: this.errorValue(error) }),
      )
      .catch((error) => this.report(error));
  }
  private errorValue(error: unknown): JsonRecord {
    const result = asError(error);
    return { code: result.code, message: result.message, location: result.location ?? null };
  }
  private finish(effect: Effect, completion: JsonRecord): void {
    if (this.isClosed || !this.effects.has(effect.id)) return;
    const pending = this.effects.get(effect.id)!;
    clearTimeout(pending.timer);
    this.effects.delete(effect.id);
    this.safe(() => {
      this.accept(this.engine.complete(effect.id, JSON.stringify(completion)));
      if (effect.kind === 'binding' && !this.isClosed)
        this.accept(this.engine.update_host(JSON.stringify(this.host())));
    });
  }
  private safe(operation: () => void) {
    try {
      this.mutate(operation);
    } catch (error) {
      this.report(error);
    }
  }
  report(error: unknown): void {
    const value = asError(error);
    for (const listener of [...this.errors]) {
      try {
        listener(value);
      } catch {
        /* Error observers cannot recursively report themselves. */
      }
    }
  }
  onError(listener: (error: ActionError) => void): () => void {
    this.errors.add(listener);
    return () => this.errors.delete(listener);
  }
  onEvent(listener: (name: string, payload: JsonValue) => void): () => void {
    this.events.add(listener);
    return () => this.events.delete(listener);
  }
  subscribe(listener: (graph: RenderNode) => void): () => void {
    this.observers.add(listener);
    return () => this.observers.delete(listener);
  }
  dispatch(id: string, event: string, payload: JsonValue = {}): void {
    const encoded = JSON.stringify(snapshot(payload));
    this.safe(() => this.accept(call(() => this.engine.dispatch(id, event, encoded))));
  }
  updateData(data: JsonRecord): void {
    const next = record(data);
    this.mutate(() =>
      this.update(this.engine.prepare_update(JSON.stringify(next)), () => {
        this.data = next;
      }),
    );
  }
  replace(document: RemoteDocument): void {
    this.mutate(() =>
      this.update(this.engine.prepare_replace(document.envelope), () => {
        this.document = document;
        this.data = document.data;
        this.motionEpoch++;
      }),
    );
  }
  private update(raw: string, commit: () => void): void {
    const candidate: Candidate = JSON.parse(raw);
    let graph: RenderNode;
    try {
      graph = this.decode(candidate);
    } catch (error) {
      this.accept(this.engine.abort());
      throw error;
    }
    const turn = call(() => this.engine.commit(candidate.token!));
    commit();
    this.acceptGraph(graph);
    this.nativeInputs = candidate.native_inputs;
    this.publish();
    this.accept(turn);
  }
  attach(attachment: Attachment): () => void {
    this.open();
    if (this.attachment) fail('Session already attached', 'attachmentConflict');
    call(() => this.engine.attach(this.owner, true));
    this.attachment = attachment;
    try {
      attachment.render(this.graph);
    } catch (error) {
      this.detach();
      throw error;
    }
    return () => {
      if (this.attachment === attachment) this.detach();
    };
  }
  private detach() {
    const attachment = this.attachment;
    this.attachment = undefined;
    if (!this.isClosed) this.engine.detach(this.owner);
    attachment?.dispose();
  }
  close(): void {
    if (this.isClosed) return;
    if (this.processing) {
      this.deferred.push(() => this.closeNow());
      return;
    }
    this.closeNow();
  }
  private closeNow(): void {
    if (this.isClosed) return;
    this.isClosed = true;
    this.engine.shutdown();
    this.detach();
    this.effects.forEach((_, id) => this.cancel(id));
    this.unsubscribers.forEach((unsubscribe) => unsubscribe());
    this.observers.clear();
    this.events.clear();
    this.errors.clear();
    this.deferred.length = 0;
    this.graphIndex.clear();
    this.themes.clear();
    this.themeBytes = 0;
    this.published = undefined;
    this.engine.free();
  }
  /** @internal */ async componentCommand(
    id: string,
    name: string,
    adapter: any,
    payload: JsonValue,
    signal: AbortSignal,
  ): Promise<unknown> {
    const find = (node: RenderNode): RenderNode | undefined =>
      node.id === id ? node : node.children.map(find).find(Boolean);
    const node = find(this.graph);
    const command = node && this.components.get(node.type)?.commands.get(name);
    if (!command) fail('Command unavailable', 'missingRef');
    const input = await validate(command.input, payload);
    signal.throwIfAborted();
    return command.handler(adapter, input, { signal });
  }
}
