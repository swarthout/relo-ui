import init, * as wasm from '../../dist/wasm/relo_wasm.js';
import { ActionError } from './value.js';

export type Engine = typeof wasm;
let engine: Engine | undefined;
let loading: Promise<Engine> | undefined;
export interface EngineOptions {
  wasmUrl?: string | URL;
  loader?: () => Promise<Engine>;
}
export function loadEngine(options: EngineOptions = {}): Promise<Engine> {
  if (!loading)
    loading = (async () => {
      try {
        if (options.loader) engine = await options.loader();
        else {
          await init(options.wasmUrl ? { module_or_path: options.wasmUrl } : undefined);
          engine = wasm;
        }
        return engine;
      } catch {
        loading = undefined;
        throw new ActionError(
          'engineUnavailable',
          'Unable to load ReloUI Wasm. Check asset URL, MIME, CORS and CSP.',
        );
      }
    })();
  return loading;
}
export function getEngine(): Engine {
  if (!engine)
    throw new ActionError('engineUnavailable', 'Await ReloUI.create() before creating documents');
  return engine;
}
