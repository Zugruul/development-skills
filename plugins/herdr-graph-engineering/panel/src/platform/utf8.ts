// UTF-8 in pure JS, with Node's rules: a lone surrogate is U+FFFD (EF BF BD).

/** The code point at i and its length in UTF-16 units. */
function codePointAt(s: string, i: number): [number, number] {
  const c = s.charCodeAt(i);
  if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
    const d = s.charCodeAt(i + 1);
    if (d >= 0xdc00 && d <= 0xdfff) return [((c - 0xd800) << 10) + (d - 0xdc00) + 0x10000, 2];
  }
  if (c >= 0xd800 && c <= 0xdfff) return [0xfffd, 1];
  return [c, 1];
}

const width = (cp: number): number => (cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4);

/** The length of s in UTF-8 bytes (Buffer.byteLength). */
export function utf8Length(s: string): number {
  let n = 0;
  for (let i = 0; i < s.length;) {
    const [cp, len] = codePointAt(s, i);
    n += width(cp);
    i += len;
  }
  return n;
}

/** The UTF-8 bytes of s (Buffer.from(s, 'utf8')). */
export function utf8Encode(s: string): Uint8Array {
  const out = new Uint8Array(utf8Length(s));
  let o = 0;
  for (let i = 0; i < s.length;) {
    const [cp, len] = codePointAt(s, i);
    i += len;
    if (cp < 0x80) out[o++] = cp;
    else if (cp < 0x800) { out[o++] = 0xc0 | (cp >> 6); out[o++] = 0x80 | (cp & 0x3f); }
    else if (cp < 0x10000) { out[o++] = 0xe0 | (cp >> 12); out[o++] = 0x80 | ((cp >> 6) & 0x3f); out[o++] = 0x80 | (cp & 0x3f); }
    else { out[o++] = 0xf0 | (cp >> 18); out[o++] = 0x80 | ((cp >> 12) & 0x3f); out[o++] = 0x80 | ((cp >> 6) & 0x3f); out[o++] = 0x80 | (cp & 0x3f); }
  }
  return out;
}

/**
 * Buffer.compare of the UTF-8 bytes of a and b (LC_ALL=C sort): UTF-8 keeps code point order, so
 * this compares code points, with a lone surrogate as U+FFFD.
 */
export function compareUtf8(a: string, b: string): number {
  let i = 0;
  let j = 0;
  while (i < a.length && j < b.length) {
    const [x, lx] = codePointAt(a, i);
    const [y, ly] = codePointAt(b, j);
    if (x !== y) return x < y ? -1 : 1;
    i += lx;
    j += ly;
  }
  return i < a.length ? 1 : j < b.length ? -1 : 0;
}
