// Text that is safe to lay out and print, one character a column (the cleaning rules of the
// removed scripts/src/doctext.sh). Used by the Markdown parser and the Mermaid renderer.

const range = (pairs: readonly (readonly [number, number])[]): string =>
  pairs.map(([a, b]) => (a === b ? `\\u{${a.toString(16)}}` : `\\u{${a.toString(16)}}-\\u{${b.toString(16)}}`)).join('');

// controls but the newline; direction marks; zero-width and combining characters, which take no column
const HIDDEN = new RegExp(`[${range([[0, 9], [11, 31], [127, 159], [173, 173], [768, 879], [1564, 1564], [6158, 6158],
  [8203, 8207], [8232, 8238], [8288, 8303], [8400, 8447], [65024, 65039], [65056, 65071], [65279, 65279],
  [65529, 65531], [917504, 917999]])}]`, 'gu');
// East Asian wide and fullwidth, and the symbols a terminal draws as emoji
const WIDE = new RegExp(`[${range([[4352, 4447], [8986, 8987], [9001, 9002], [9193, 9196], [9200, 9200], [9203, 9203], [9725, 9726],
  [9748, 9749], [9800, 9811], [9855, 9855], [9875, 9875], [9889, 9889], [9898, 9899], [9917, 9918], [9924, 9925],
  [9934, 9934], [9940, 9940], [9962, 9962], [9970, 9971], [9973, 9973], [9978, 9978], [9981, 9981], [9989, 9989],
  [9994, 9995], [10024, 10024], [10060, 10060], [10062, 10062], [10067, 10069], [10071, 10071], [10133, 10135],
  [10160, 10160], [10175, 10175], [11035, 11036], [11088, 11088], [11093, 11093], [11904, 12350], [12353, 13311],
  [13312, 19903], [19968, 40959], [40960, 42191], [43360, 43391], [44032, 55203], [63744, 64255], [65040, 65049],
  [65072, 65135], [65280, 65376], [65504, 65510], [94176, 101631], [110576, 111359], [126980, 126980],
  [127183, 127183], [127374, 127374], [127377, 127386], [127488, 127743], [127744, 128591], [128640, 128767],
  [128992, 129003], [129292, 129535], [129648, 129791], [131072, 196605], [196608, 262141]])}]`, 'gu');
/** A character or a grapheme that a terminal draws in two cells. */
export const isWide = (s: string): boolean => s.search(WIDE) >= 0;
// any other character outside the first plane is two UTF-16 units: one □ keeps one unit a column
const ASTRAL = /[\u{10000}-\u{10FFFF}]/gu;

/** Text that is safe to lay out and print. A newline stays; a tab is 4 spaces. */
export function cleanText(s: string): string {
  if (!/[^\x20-\x7e\n]/.test(s)) return s;
  return s.normalize('NFC').replace(/\r\n?/g, '\n').replace(/\t/g, '    ').replace(HIDDEN, '').replace(WIDE, '□').replace(ASTRAL, '□');
}
