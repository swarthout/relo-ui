import { fail, snapshot, equal, type Schema, type JsonValue } from '@relo-ui/web';
export function validator<T>(decode: (input: unknown) => T): Schema<T> {
  return {
    '~standard': { version: 1, vendor: 'relo-ui', validate: (input) => ({ value: decode(input) }) },
  };
}
export const jsonSchema = validator(snapshot);
const bytes = (value: string) => new TextEncoder().encode(value).length;
function string(value: unknown): string {
  if (typeof value !== 'string') fail('Expected string');
  return value;
}
function number(value: unknown): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) fail('Expected finite number');
  return value;
}
function boolean(value: unknown): boolean {
  if (typeof value !== 'boolean') fail('Expected boolean');
  return value;
}
function list(value: unknown): any[] {
  if (!Array.isArray(value)) fail('Expected list');
  return value;
}
function object(value: unknown): Record<string, any> {
  if (!value || typeof value !== 'object' || Array.isArray(value)) fail('Expected record');
  return value;
}
function args(value: unknown, keys: string[]) {
  const result = object(value);
  if (Object.keys(result).some((key) => !keys.includes(key))) fail('Unknown action argument');
  return result;
}
function optional(value: unknown) {
  return value === undefined || value === null ? undefined : string(value);
}
function id(value: unknown): string {
  if (typeof value === 'string') {
    if (bytes(value) > 256) fail('ID limit');
    return `s:${value}`;
  }
  return `n:${number(value)}`;
}
function locale(value: unknown): string {
  const name = optional(value) ?? 'en_US';
  if (!/^[A-Za-z0-9_-]{1,64}$/.test(name)) fail('Invalid locale');
  return name.replaceAll('_', '-');
}
function date(value: string): Date {
  if (
    !/^\d{4}-\d{2}-\d{2}$/.test(value) ||
    Number(value.slice(0, 4)) < 1 ||
    Number(value.slice(0, 4)) > 9998
  )
    fail('Expected ISO date');
  const result = new Date(0);
  result.setUTCFullYear(
    Number(value.slice(0, 4)),
    Number(value.slice(5, 7)) - 1,
    Number(value.slice(8)),
  );
  result.setUTCHours(0, 0, 0, 0);
  if (result.toISOString().slice(0, 10) !== value) fail('Invalid date');
  return result;
}
const iso = (value: Date) => value.toISOString().slice(0, 10);
const dateFormatters = new Map<string, Intl.DateTimeFormat>();
function formatter(name: string, options: Intl.DateTimeFormatOptions) {
  const key = JSON.stringify([name, options]);
  const cached = dateFormatters.get(key);
  if (cached) return cached;
  let value: Intl.DateTimeFormat;
  try {
    value = new Intl.DateTimeFormat(name, { timeZone: 'UTC', ...options });
  } catch {
    value = new Intl.DateTimeFormat('en-US', { timeZone: 'UTC', ...options });
  }
  if (dateFormatters.size >= 32) dateFormatters.delete(dateFormatters.keys().next().value!);
  dateFormatters.set(key, value);
  return value;
}
export function calendarPage(input: unknown) {
  const a = args(input, ['month', 'locale', 'weekStart', 'today', 'min', 'max']),
    month = string(a.month),
    first = date(`${month}-01`),
    year = first.getUTCFullYear();
  if (year < 2 || year > 9997) fail('Month boundary');
  const weekStart = a.weekStart === undefined ? 0 : number(a.weekStart);
  if (!Number.isInteger(weekStart) || weekStart < 0 || weekStart > 6) fail('Week start limit');
  const min = optional(a.min),
    max = optional(a.max),
    today = optional(a.today);
  if (min) date(min);
  if (max) date(max);
  if (today) date(today);
  if (min && max && min > max) fail('Invalid limits');
  const loc = locale(a.locale),
    shift = (days = 0, months = 0) => {
      const value = new Date(first);
      value.setUTCMonth(value.getUTCMonth() + months);
      value.setUTCDate(value.getUTCDate() + days);
      return value;
    };
  const previous = iso(shift(0, -1)).slice(0, 7),
    next = iso(shift(0, 1)).slice(0, 7),
    offset = (first.getUTCDay() - weekStart + 7) % 7;
  const weekday = formatter(loc, { weekday: 'short' }),
    full = formatter(loc, { dateStyle: 'full' });
  return {
    month,
    title: formatter(loc, { month: 'long', year: 'numeric' }).format(first),
    previousMonth: previous,
    nextMonth: next,
    canPrevious: Number(previous.slice(0, 4)) >= 2 && (!min || iso(shift(-1)) >= min),
    canNext: Number(next.slice(0, 4)) <= 9997 && (!max || iso(shift(0, 1)) <= max),
    weekdays: Array.from({ length: 7 }, (_, i) => ({
      id: i,
      label: weekday
        .format(date(`2024-01-${String(7 + ((i + weekStart) % 7)).padStart(2, '0')}`))
        .slice(0, 1),
    })),
    days: Array.from({ length: 42 }, (_, i) => {
      const day = shift(i - offset),
        key = iso(day);
      return {
        id: key,
        date: key,
        text: String(day.getUTCDate()),
        label: full.format(day),
        outside: day.getUTCMonth() !== first.getUTCMonth(),
        today: key === today,
        disabled: !!((min && key < min) || (max && key > max)),
      };
    }),
  };
}
export function select(input: unknown): JsonValue {
  const a = args(input, ['value', 'item', 'mode', 'required']),
    item = a.item,
    value = a.value ?? null,
    mode = optional(a.mode) ?? 'single',
    required = a.required === undefined ? false : boolean(a.required);
  id(item);
  if (mode === 'single') {
    if (value !== null) id(value);
    return equal(value, item) && !required ? null : item;
  }
  if (mode === 'multiple') {
    const rows = [...list(value)];
    if (rows.length > 256 || new Set(rows.map(id)).size !== rows.length)
      fail('Invalid multiple selection');
    const index = rows.findIndex((value) => equal(value, item));
    if (index >= 0) {
      if (!required || rows.length > 1) rows.splice(index, 1);
    } else {
      if (rows.length === 256) fail('Selection limit');
      rows.push(item);
    }
    return rows;
  }
  if (mode === 'range') {
    const chosen = string(item);
    date(chosen);
    const range = value === null ? {} : args(value, ['start', 'end']),
      start = optional(range.start),
      end = optional(range.end);
    if (start) date(start);
    if (end) {
      date(end);
      if (!start || start > end) fail('Invalid range');
    }
    return start && !end
      ? { start: chosen < start ? chosen : start, end: chosen > start ? chosen : start }
      : { start: chosen, end: null };
  }
  return fail('Unknown selection mode');
}
export function query(input: unknown) {
  const a = args(input, ['query', 'items', 'locale']),
    query = string(a.query),
    items = list(a.items),
    loc = locale(a.locale);
  if (bytes(query) > 1024 || items.length > 5000) fail('Query size limit');
  const folded = (text: string) =>
      text
        .toLocaleLowerCase(loc)
        .normalize('NFD')
        .replace(/\p{M}+/gu, ''),
    needle = folded(query),
    ids = new Set<string>();
  return items
    .map((item, index) => {
      const row = object(item),
        key = id(row.id);
      if (ids.has(key)) fail('Duplicate ID');
      ids.add(key);
      const label = string(row.label);
      if (bytes(label) > 1024) fail('Label limit');
      const keywords = row.keywords === undefined ? [] : list(row.keywords);
      if (keywords.length > 64) fail('Keywords limit');
      const joined = keywords.map(string).join(' ');
      if (bytes(joined) > 4096) fail('Keywords size limit');
      const text = folded(`${label} ${joined}`);
      return {
        item,
        index,
        rank: !needle || text.startsWith(needle) ? 0 : 1,
        match: !needle || text.includes(needle),
      };
    })
    .filter((row) => row.match)
    .sort((a, b) => a.rank - b.rank || a.index - b.index)
    .map((row) => row.item);
}
function toastItem(input: unknown) {
  const row = args(input, ['id', 'title', 'description', 'duration', 'active']);
  id(row.id);
  const title = optional(row.title) ?? '',
    description = optional(row.description) ?? '',
    duration = row.duration === undefined ? 5000 : number(row.duration);
  if (row.active !== undefined) boolean(row.active);
  if (bytes(title) > 1024 || bytes(description) > 4096 || duration < 0 || duration > 60000)
    fail('Toast limits');
  return { id: row.id, title, description, duration };
}
function toastRows(input: unknown) {
  const rows = list(input).map(toastItem);
  if (rows.length > 64 || new Set(rows.map((row) => id(row.id))).size !== rows.length)
    fail('Invalid toast queue');
  return rows;
}
const projected = (rows: ReturnType<typeof toastRows>) =>
  rows.map((row, index) => ({ ...row, active: index < 3 }));
export function toastPush(input: unknown) {
  const a = args(input, ['value', 'item']),
    rows = toastRows(a.value ?? []),
    item = toastItem(a.item),
    index = rows.findIndex((row) => equal(row.id, item.id));
  if (index >= 0) rows[index] = item;
  else {
    if (rows.length >= 64) fail('Toast queue limit');
    rows.push(item);
  }
  return projected(rows);
}
export function toastRemove(input: unknown) {
  const a = args(input, ['value', 'id', 'ids']);
  if ((a.id === undefined) === (a.ids === undefined)) fail('Provide id or ids');
  const ids = a.id === undefined ? list(a.ids) : [a.id];
  if (ids.length > 64) fail('Toast removal limit');
  const keys = new Set(ids.map(id));
  return projected(toastRows(a.value ?? []).filter((row) => !keys.has(id(row.id))));
}
