import { ReloRuntime } from './core/runtime.js';
import { loadEngine, type EngineOptions } from './core/engine.js';
import { RemoteSurface, supportedBuiltins, type MountOptions } from './dom/renderer.js';
export * from './core/index.js';
export * from './dom/index.js';
export class ReloUI extends ReloRuntime {
  constructor() {
    super();
    this.supportedBuiltins = supportedBuiltins;
  }
  static override async create(options: EngineOptions = {}): Promise<ReloUI> {
    await loadEngine(options);
    return new ReloUI();
  }
  mount(container: HTMLElement, options: MountOptions): RemoteSurface {
    return new RemoteSurface(container, options);
  }
}
