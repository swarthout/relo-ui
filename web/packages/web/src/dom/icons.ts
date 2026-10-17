// Portable symbol names use deterministic vector geometry instead of font glyphs.
// Coordinates are SDK-authored, not downloaded SVG/HTML.
export const namedIcons: Readonly<Record<string, string>> = {
  search: 'M21 21l-5-5 M19 10.5a8.5 8.5 0 1 1-17 0 8.5 8.5 0 0 1 17 0',
  heart:
    'M20.8 4.6a5.5 5.5 0 0 0-7.8 0L12 5.7l-1.1-1.1a5.5 5.5 0 0 0-7.8 7.8L12 21l8.8-8.6a5.5 5.5 0 0 0 0-7.8z',
  'heart.fill':
    'M20.8 4.6a5.5 5.5 0 0 0-7.8 0L12 5.7l-1.1-1.1a5.5 5.5 0 0 0-7.8 7.8L12 21l8.8-8.6a5.5 5.5 0 0 0 0-7.8z',
  suitcase: 'M7 5V3h10v2 M4 5h16v16H4z M8 5v16 M16 5v16',
  ski: 'M13 2a1.5 1.5 0 1 0 0 3 1.5 1.5 0 0 0 0-3 M11 6l-3 6 5 2 2 5 M11 6l4 5h5 M3 21h17l2-2 M6 10l-3 8 M18 10l3 8',
  gift: 'M3 8h18v4H3z M5 12v9h14v-9 M12 8v13 M12 8H7a3 3 0 1 1 3-3z M12 8h5a3 3 0 1 0-3-3z',
  tag: 'M3 3h8l10 10-8 8L3 11z M7 7h.01',
  news: 'M3 3h16v18H3z M19 7h3v14 M7 7h8 M7 11h8 M7 15h3 M7 18h8',
  shield: 'M12 2l9 4v6c0 5-9 10-9 10S3 17 3 12V6z',
  bell: 'M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9 M9 21h6 M12 2V1',
  menu: 'M3 6h18 M3 12h18 M3 18h18',
  back: 'M15 4l-8 8 8 8',
  more: 'M4 12h.01 M12 12h.01 M20 12h.01',
  check: 'M4 12l5 5L20 6',
  star: 'M12 2l3 6.2 7 .9-5 4.9 1.2 7L12 17.7 5.8 21 7 14 2 9.1l7-.9z',
  circle: 'M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0',
  person: 'M16 6a4 4 0 1 1-8 0 4 4 0 0 1 8 0 M4 22v-3a8 8 0 0 1 16 0v3',
};
