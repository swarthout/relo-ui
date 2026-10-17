import { fail, equal, snapshot, type JsonValue } from './value.js';
import { validateSync, type Schema, type PropsDecoder } from './schema.js';

export class HostBinding<T> {
  private current: T;
  private readonly observers = new Set<() => void>();
  constructor(
    private readonly options: { schema: Schema<T>; initial: T; set?: (value: T) => void },
  ) {
    this.current = this.decode(options.initial);
  }
  private decode(value: unknown): T {
    return snapshot(validateSync(this.options.schema, snapshot(value))) as T;
  }
  get value(): T {
    return this.current;
  }
  update(value: T): void {
    const next = this.decode(value);
    if (equal(this.current as JsonValue, next as JsonValue)) return;
    this.current = next;
    for (const observer of [...this.observers]) observer();
  }
  /** @internal */ write(value: JsonValue): void {
    if (!this.options.set) fail('Read-only host binding');
    const next = this.decode(value);
    this.options.set(next);
    this.update(next);
  }
  subscribe(observer: () => void): () => void {
    this.observers.add(observer);
    return () => this.observers.delete(observer);
  }
}
export interface EffectContext {
  signal: AbortSignal;
}
export interface RemoteNavigation {
  supports?(route: string): boolean | undefined;
  open(
    request: { route: string; payload: JsonValue; presentation: 'push' | 'modal' },
    context: EffectContext,
  ): void | Promise<void>;
  close(context: EffectContext): void | Promise<void>;
}
export interface ComponentContext {
  emit(event: string, payload?: JsonValue): void;
  requestLayout(): void;
  report(error: unknown): void;
  readonly signal: AbortSignal;
  /** Optional platform integration supplied once per surface. */
  readonly host?: unknown;
}
export interface ComponentAdapter<P = any> {
  update(props: P): void;
  dispose(): void;
  setVisible?(visible: boolean): void;
}
export interface ComponentHost {
  context: unknown;
  dispose(): void;
}
export interface ComponentDefinition<P, A extends ComponentAdapter<P>> {
  props: PropsDecoder<P>;
  create(context: ComponentContext): A;
  host?: { key: symbol; create(): ComponentHost };
}
export class ComponentRegistration<P, A extends ComponentAdapter<P>> {
  readonly events = new Set<string>();
  readonly commands = new Map<
    string,
    { input: Schema<any>; handler: (adapter: A, input: any, context: EffectContext) => unknown }
  >();
  maximumChildren = 0;
  constructor(
    readonly name: string,
    readonly definition: ComponentDefinition<P, A>,
    private readonly checkName: (name: string) => void,
  ) {}
  event(name: string): this {
    this.checkName(name);
    if (this.events.has(name)) fail(`Duplicate event: ${name}`);
    this.events.add(name);
    return this;
  }
  command<S extends Schema>(
    name: string,
    options: { input: S },
    handler: (adapter: A, input: import('./schema.js').Infer<S>, context: EffectContext) => unknown,
  ): this {
    this.checkName(name);
    if (this.commands.has(name)) fail(`Duplicate command: ${name}`);
    this.commands.set(name, { input: options.input, handler });
    return this;
  }
  children(maximum: number): this {
    if (!Number.isInteger(maximum) || maximum < 1 || maximum > 64)
      fail('Native child limit must be 1...64');
    this.maximumChildren = maximum;
    return this;
  }
  /** @internal */ snapshot(): ComponentRegistration<P, A> {
    const result = new ComponentRegistration(this.name, this.definition, this.checkName);
    this.events.forEach((name) => result.events.add(name));
    this.commands.forEach((value, name) => result.commands.set(name, value));
    result.maximumChildren = this.maximumChildren;
    return result;
  }
}
