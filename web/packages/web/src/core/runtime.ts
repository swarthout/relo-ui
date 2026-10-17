import { loadEngine, getEngine, type EngineOptions } from './engine.js';
import { RemoteDocument } from './document.js';
import { RemoteSession } from './session.js';
import {
  ComponentRegistration,
  type ComponentDefinition,
  type ComponentAdapter,
  type HostBinding,
  type RemoteNavigation,
  type EffectContext,
} from './contracts.js';
import { validate, type Schema, type Infer } from './schema.js';
import { call, fail, snapshot, type JsonValue } from './value.js';

export class ReloRuntime {
  readonly actions = new Map<
    string,
    (payload: JsonValue, context: EffectContext) => Promise<JsonValue>
  >();
  readonly components = new Map<string, ComponentRegistration<any, any>>();
  readonly bindings = new Map<string, HostBinding<any>>();
  navigation?: RemoteNavigation;
  motionPolicy: 'system' | 'reduced' | 'off' = 'system';
  supportedBuiltins?: ReadonlySet<string>;
  static async create(options: EngineOptions = {}): Promise<ReloRuntime> {
    await loadEngine(options);
    return new ReloRuntime();
  }
  private check(name: string, kind: string, registry?: Map<string, unknown>) {
    if (!getEngine().valid_registration(name, kind) || registry?.has(name))
      fail(`Duplicate or invalid ${kind}: ${name}`);
  }
  action<I extends Schema, O extends Schema>(
    name: string,
    options: { input: I; output: O },
    handler: (input: Infer<I>, context: EffectContext) => unknown | Promise<unknown>,
  ): this {
    this.check(name, 'action', this.actions);
    this.actions.set(name, async (payload, context) => {
      const input = await validate(options.input, payload);
      context.signal.throwIfAborted();
      const result = await handler(input as Infer<I>, context);
      context.signal.throwIfAborted();
      return snapshot(await validate(options.output, result));
    });
    return this;
  }
  binding<T>(name: string, binding: HostBinding<T>): this {
    this.check(name, 'binding', this.bindings);
    this.bindings.set(name, binding);
    return this;
  }
  component<P, A extends ComponentAdapter<P>>(
    name: string,
    definition: ComponentDefinition<P, A>,
  ): ComponentRegistration<P, A> {
    this.check(name, 'component', this.components);
    const registration = new ComponentRegistration(name, definition, (name) =>
      this.check(name, 'identifier'),
    );
    this.components.set(name, registration);
    return registration;
  }
  session(document: RemoteDocument): RemoteSession {
    return call(() => new RemoteSession(this, document));
  }
}
