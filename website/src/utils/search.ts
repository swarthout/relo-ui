export type SearchEntry = {
  title: string;
  url: string;
  text: string;
  kind: string;
  section: string;
  terms: string[];
};
const aliases: Record<string, string[]> = {
  "animation speed": [
    "/docs/reference/motion/spring",
    "/docs/reference/motion/duration",
  ],
  "spring-response": ["/docs/reference/motion/spring"],
  hide: ["/docs/reference/attributes/show", "/docs/reference/attributes/if"],
  padding: ["/docs/reference/styles/spacing"],
  "motion-none": ["/docs/reference/motion/policy"],
};
const normalize = (text: string) =>
  text.toLowerCase().replace(/[`*]/g, "").trim();

/** Prefer exact API destinations, then section/title matches, then prose. */
export function rankEntries(
  entries: SearchEntry[],
  query: string,
  limit = 12,
): SearchEntry[] {
  const term = normalize(query);
  const words = term.split(/\s+/).filter(Boolean);
  const preferred =
    aliases[term] ??
    (/^duration-\d+$/.test(term) ? ["/docs/reference/motion/duration"] : []);
  const family = term.replace(/-\d+(?:\.\d+)?$/, "-n");
  return entries
    .map((entry, order) => {
      const title = normalize(entry.title);
      const terms = entry.terms.map(normalize);
      const exact =
        title === term || terms.includes(term) || terms.includes(family);
      const match = words.every((word) =>
        normalize(
          entry.title + " " + entry.text + " " + entry.terms.join(" "),
        ).includes(word),
      );
      const pin = preferred.includes(entry.url);
      const score =
        (pin ? 1000 : 0) +
        (exact ? 250 : 0) +
        (title.includes(term) ? 80 : 0) +
        (entry.kind === "Reference" ? 30 : 0) +
        (entry.url.includes("#") ? 5 : 10) +
        words.reduce((sum, word) => sum + (title.includes(word) ? 10 : 0), 0);
      return {
        entry,
        score: term ? score : 0,
        order,
        match: !term || match || exact || pin,
      };
    })
    .filter((item) => item.match)
    .sort((a, b) => b.score - a.score || a.order - b.order)
    .slice(0, limit)
    .map(({ entry }) => entry);
}
