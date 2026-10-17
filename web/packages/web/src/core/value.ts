export type JsonValue =
  | null
  | boolean
  | number
  | string
  | JsonValue[]
  | { [key: string]: JsonValue };
export type JsonRecord = { [key: string]: JsonValue };

export class ActionError extends Error {
  constructor(
    public readonly code: string,
    message: string,
    public readonly location?: string,
  ) {
    super(message);
    this.name = 'ActionError';
  }
}
export function asError(error: unknown): ActionError {
  if (error instanceof ActionError) return error;
  if (typeof error === 'string') {
    try {
      const value = JSON.parse(error);
      if (typeof value.code === 'string' && typeof value.message === 'string')
        return new ActionError(value.code, value.message, value.location ?? undefined);
    } catch {
      /* Host exceptions do not expose arbitrary messages. */
    }
  }
  return new ActionError('unavailable', 'Host operation failed');
}
export function fail(message: string, code = 'invalidArguments'): never {
  throw new ActionError(code, message);
}
export function call<T>(operation: () => T): T {
  try {
    return operation();
  } catch (error) {
    throw asError(error);
  }
}
const encoder = new TextEncoder();
function scalarString(value: string) {
  for (let i = 0; i < value.length; i++) {
    const unit = value.charCodeAt(i);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      const next = value.charCodeAt(++i);
      if (!(next >= 0xdc00 && next <= 0xdfff)) fail('Ill-formed Unicode');
    } else if (unit >= 0xdc00 && unit <= 0xdfff) fail('Ill-formed Unicode');
  }
}
/** Snapshot before crossing the engine boundary; never invoke getters or toJSON. */
export function snapshot(value: unknown): JsonValue {
  const ancestors = new Set<object>();
  let work = 0;
  function visit(item: unknown, depth: number): JsonValue {
    if (++work > 100_000 || depth > 64) fail('JSON value limit', 'limitExceeded');
    if (item === null || typeof item === 'boolean') return item;
    if (typeof item === 'string') {
      scalarString(item);
      return item;
    }
    if (typeof item === 'number') {
      if (!Number.isFinite(item)) fail('Expected finite number');
      return item;
    }
    if (typeof item !== 'object' || ancestors.has(item)) fail('Expected acyclic JSON value');
    const array = Array.isArray(item);
    if (
      !array &&
      Object.getPrototypeOf(item) !== Object.prototype &&
      Object.getPrototypeOf(item) !== null
    )
      fail('Expected plain JSON record');
    if (Object.getOwnPropertySymbols(item).length) fail('Symbol properties are not JSON');
    ancestors.add(item);
    const result: JsonValue[] | JsonRecord = array ? [] : Object.create(null);
    for (const key of Object.keys(item)) {
      scalarString(key);
      const descriptor = Object.getOwnPropertyDescriptor(item, key)!;
      if (!('value' in descriptor)) fail('JSON accessors are unsupported');
      if (array && (!/^(0|[1-9]\d*)$/.test(key) || Number(key) >= (item as unknown[]).length))
        fail('Unexpected array property');
      (result as JsonRecord)[key] = visit(descriptor.value, depth + 1);
    }
    if (array && (result as JsonValue[]).length !== (item as unknown[]).length)
      fail('Sparse arrays are unsupported');
    if (array && Object.keys(result).length !== (item as unknown[]).length)
      fail('Sparse arrays are unsupported');
    ancestors.delete(item);
    return Object.freeze(result) as JsonValue;
  }
  const result = visit(value, 0);
  if (encoder.encode(JSON.stringify(result)).length > 8 * 1024 * 1024)
    fail('JSON size limit', 'limitExceeded');
  return result;
}
export function record(value: unknown): JsonRecord {
  const result = snapshot(value);
  if (result === null || typeof result !== 'object' || Array.isArray(result))
    fail('Expected record');
  return result;
}
export function equal(a: JsonValue, b: JsonValue): boolean {
  if (a === b) return true;
  if (
    !a ||
    !b ||
    typeof a !== 'object' ||
    typeof b !== 'object' ||
    Array.isArray(a) !== Array.isArray(b)
  )
    return false;
  const keys = Object.keys(a);
  return (
    keys.length === Object.keys(b).length &&
    keys.every(
      (key) => Object.hasOwn(b, key) && equal((a as JsonRecord)[key], (b as JsonRecord)[key]),
    )
  );
}
