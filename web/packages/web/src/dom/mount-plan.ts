import { getEngine } from '../core/engine.js';
import type { RemoteSession, RenderNode } from '../core/session.js';

interface Handle {
  slot: number;
  generation: number;
}
interface Entry {
  handle: Handle;
  materialized: boolean;
}
const address = (node: Handle) => `${node.slot}:${node.generation}`;

/** One logical identity journal per attachment, including unmounted list rows. */
export class MountPlan {
  private readonly engine = new (getEngine().WasmMountTree)(1);
  private readonly entries = new Map<string, Entry>();
  private readonly keys = new Map<string, string>();
  changed = new Set<string>();
  retired: string[] = [];
  replaced = false;
  private closed = false;

  update(session: RemoteSession, root: RenderNode, replace: boolean) {
    if (this.closed) return;
    const token = session.prepareMount(this.engine, root.id, replace);
    const result = JSON.parse(this.engine.commit(token));
    this.changed = new Set(result.changed);
    this.retired = result.retired;
    this.replaced = result.replaced;
    for (const operation of result.batch.operations) {
      if (operation.op === 'create') {
        this.entries.set(operation.key, {
          handle: operation.node,
          materialized: operation.properties.materialized,
        });
        this.keys.set(address(operation.node), operation.key);
      } else if (operation.op === 'update') {
        const key = this.keys.get(address(operation.node))!;
        if ('materialized' in operation.properties.set)
          this.entries.get(key)!.materialized = operation.properties.set.materialized;
      } else if (operation.op === 'retire') {
        const key = this.keys.get(address(operation.node));
        if (key && address(this.entries.get(key)!.handle) === address(operation.node))
          this.entries.delete(key);
        this.keys.delete(address(operation.node));
      }
    }
  }
  materialized(id: string) {
    return this.entries.get(id)?.materialized !== false;
  }
  incarnation(id: string) {
    const entry = this.entries.get(id);
    return entry ? address(entry.handle) : undefined;
  }
  dispose() {
    if (this.closed) return;
    this.closed = true;
    this.entries.clear();
    this.keys.clear();
    this.changed.clear();
    this.retired = [];
    this.engine.free();
  }
}
