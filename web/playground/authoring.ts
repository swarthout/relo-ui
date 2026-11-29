export type ComponentImport = { namespace: string; name: string; tag: string };

/** Lower an edited screen against the prebundled definitions for this demo. */
export function compileScreen(
  source: string,
  definitions: string,
  imports: ComponentImport[],
): string {
  if (!imports.length) return definitions ? `<UI>\n${definitions}\n${source}\n</UI>` : source;
  if (source.length > 1024 * 1024 || /<!\s*(?:DOCTYPE|ENTITY)/i.test(source))
    throw new Error('Forbidden or oversized XML');
  const document = new DOMParser().parseFromString(source, 'application/xml');
  if (
    document.getElementsByTagNameNS(
      'http://www.mozilla.org/newlayout/xml/parsererror.xml',
      'parsererror',
    ).length
  )
    throw new Error('Invalid XML');

  const names = new Map(imports.map(({ namespace, name, tag }) => [`{${namespace}}${name}`, tag]));
  let count = 0;
  function lower(element: Element, depth: number): Element {
    if (++count > 10000 || depth > 64) throw new Error('XML complexity limit');
    let tag = element.localName;
    if (element.namespaceURI) {
      const emitted = names.get(`{${element.namespaceURI}}${tag}`);
      if (!emitted) throw new Error(`Unknown component ${element.tagName} in this demo`);
      tag = emitted;
    }
    const result = document.createElementNS(null, tag);
    for (const attribute of element.attributes) {
      if (attribute.namespaceURI === 'http://www.w3.org/2000/xmlns/') {
        if (attribute.name === 'xmlns' && attribute.value)
          throw new Error('Use a prefix for component namespaces');
        continue;
      }
      if (attribute.namespaceURI) throw new Error('Qualified attributes are unsupported');
      result.setAttribute(attribute.name, attribute.value);
    }
    for (const child of element.childNodes)
      result.append(
        child.nodeType === Node.ELEMENT_NODE
          ? lower(child as Element, depth + 1)
          : child.cloneNode(),
      );
    return result;
  }

  const compiled = new XMLSerializer().serializeToString(lower(document.documentElement, 1));
  return definitions ? `<UI>\n${definitions}\n${compiled}\n</UI>` : compiled;
}
