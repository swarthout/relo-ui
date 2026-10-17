import type { Mounted } from './renderer.js';
let sequence = 0;
const id = (element: Element) => (element.id ||= `relo-semantics-${++sequence}`);
const target = (value: Mounted) =>
  value.node.props.semantics && value.node.props.semantics !== 'none'
    ? value.element
    : (value.content ?? value.element);
export function coordinateTables(nodes: Iterable<Mounted>) {
  const all = [...nodes];
  for (const value of all)
    for (const name of [
      'aria-rowcount',
      'aria-colcount',
      'aria-rowindex',
      'aria-colindex',
      'aria-owns',
    ])
      target(value).removeAttribute(name);
  for (const table of all.filter((value) => value.node.props.semantics === 'table')) {
    const rows: Mounted[] = [];
    const walk = (value: Mounted) => {
      if (value !== table && value.node.props.semantics === 'table') return;
      if (value.node.props.semantics === 'row') rows.push(value);
      else value.children.forEach(walk);
    };
    walk(table);
    const cells = rows.map((row) => {
      const result: Mounted[] = [];
      const collect = (value: Mounted) => {
        if (value !== row && ['table', 'row'].includes(value.node.props.semantics)) return;
        if (['cell', 'columnHeader', 'rowHeader'].includes(value.node.props.semantics))
          result.push(value);
        else value.children.forEach(collect);
      };
      collect(row);
      return result;
    });
    const element = target(table);
    element.setAttribute('aria-rowcount', String(rows.length));
    element.setAttribute(
      'aria-colcount',
      String(table.node.props.columns ?? Math.max(0, ...cells.map((row) => row.length))),
    );
    if (rows.length)
      element.setAttribute('aria-owns', rows.map((row) => id(target(row))).join(' '));
    rows.forEach((row, r) => {
      target(row).setAttribute('aria-rowindex', String(r + 1));
      if (cells[r].length)
        target(row).setAttribute('aria-owns', cells[r].map((cell) => id(target(cell))).join(' '));
      cells[r].forEach((cell, c) => {
        const el = target(cell);
        el.setAttribute('aria-rowindex', String(r + 1));
        el.setAttribute('aria-colindex', String(c + 1));
        const headers = [
          ...cells.flatMap((row) =>
            row[c]?.node.props.semantics === 'columnHeader' ? [row[c]] : [],
          ),
          ...cells[r].filter((cell) => cell.node.props.semantics === 'rowHeader'),
        ].filter((header) => header !== cell);
        const own =
          el
            .getAttribute('aria-describedby')
            ?.split(' ')
            .filter((id) => !id.startsWith('relo-semantics-')) ?? [];
        if (headers.length || own.length)
          el.setAttribute(
            'aria-describedby',
            [...own, ...headers.map((header) => id(target(header)))].join(' '),
          );
        else el.removeAttribute('aria-describedby');
      });
    });
  }
}
