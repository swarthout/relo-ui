import { getEngine } from './engine.js';
import { call, record, type JsonRecord } from './value.js';

export interface DocumentEnvelope {
  source: string;
  data?: JsonRecord;
  format?: number;
  id?: string;
  revision?: string;
}
export class RemoteDocument {
  private constructor(
    readonly source: string,
    readonly data: JsonRecord,
    readonly envelope: string,
  ) {
    Object.freeze(this);
  }
  static create(envelope: DocumentEnvelope): RemoteDocument {
    return this.decode(JSON.stringify(record(envelope)));
  }
  static decode(envelope: string): RemoteDocument {
    const normalized = call(() => getEngine().compile_document(envelope));
    const value = JSON.parse(normalized);
    return new RemoteDocument(value.source, record(value.data), normalized);
  }
}
