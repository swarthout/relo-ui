import { ActionError, asError, fail, snapshot, type JsonValue } from './value.js';

/** Structural Standard Schema v1 compatibility, with no validator runtime dependency. */
export interface Schema<T = unknown> {
  readonly '~standard': {
    readonly version: 1;
    readonly vendor: string;
    readonly types?: { readonly input: unknown; readonly output: T };
    readonly validate: (
      value: unknown,
    ) =>
      | { readonly value: T; readonly issues?: undefined }
      | { readonly issues: readonly { readonly message: string }[] }
      | Promise<
          | { readonly value: T; readonly issues?: undefined }
          | { readonly issues: readonly { readonly message: string }[] }
        >;
  };
}
export type Infer<S> = S extends Schema<infer T> ? T : never;
type Result<T> = Awaited<ReturnType<Schema<T>['~standard']['validate']>>;
function checked<T>(result: Result<T>): T {
  if (result.issues) fail('Invalid registered input');
  return result.value;
}
export async function validate<T>(schema: Schema<T>, input: unknown): Promise<T> {
  return checked(await schema['~standard'].validate(input));
}
export function validateSync<T>(schema: Schema<T>, input: unknown): T {
  const result = schema['~standard'].validate(input);
  if (result && 'then' in result) {
    Promise.resolve(result).catch(() => {});
    fail('Props and bindings require synchronous validators');
  }
  return checked(result as Result<T>);
}
export interface PropValue {
  value: JsonValue;
  literal: boolean;
}
interface LiteralField<S extends Schema> {
  readonly literalKind: 'number' | 'boolean';
  readonly schema: S;
}
export const literal = {
  number<S extends Schema<number>>(schema: S): LiteralField<S> {
    return { literalKind: 'number', schema };
  },
  boolean<S extends Schema<boolean>>(schema: S): LiteralField<S> {
    return { literalKind: 'boolean', schema };
  },
};
type Field = Schema | LiteralField<Schema>;
type FieldType<F> = F extends LiteralField<infer S> ? Infer<S> : Infer<F>;
export interface PropsDecoder<P> {
  decode(props: Readonly<Record<string, PropValue>>): P;
}
export type InferProps<S> = S extends PropsDecoder<infer P> ? P : never;
export class NativePropError extends ActionError {
  constructor(
    readonly prop: string,
    message: string,
  ) {
    super('invalidArguments', message);
  }
}
export function nativeProps<F extends Record<string, Field>>(
  fields: F,
): PropsDecoder<{ [K in keyof F]: FieldType<F[K]> }> {
  return {
    decode(props) {
      for (const key of Object.keys(props))
        if (!Object.hasOwn(fields, key))
          throw new NativePropError(key, `Unknown native prop: ${key}`);
      const result = Object.create(null);
      for (const [key, field] of Object.entries(fields)) {
        try {
          const prop = props[key];
          let value: unknown = prop?.value;
          const wrapped = 'literalKind' in field;
          if (wrapped && prop?.literal) {
            if (typeof value !== 'string') fail(`Invalid literal prop: ${key}`);
            if (field.literalKind === 'boolean') {
              if (value !== 'true' && value !== 'false') fail(`Expected literal boolean: ${key}`);
              value = value === 'true';
            } else {
              if (!/^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?$/.test(value))
                fail(`Expected literal number: ${key}`);
              value = Number(value);
              if (!Number.isFinite(value)) fail(`Expected finite literal: ${key}`);
            }
          }
          const decoded = validateSync(wrapped ? field.schema : field, value);
          if (decoded !== undefined) result[key] = snapshot(decoded);
        } catch (error) {
          throw new NativePropError(key, asError(error).message);
        }
      }
      return Object.freeze(result);
    },
  };
}
