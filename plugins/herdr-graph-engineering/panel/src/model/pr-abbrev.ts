// The short names of the repositories in the PRs column of the epics screen: "ds#1052". Data module
// (panel/module-kinds.txt). The default is from the repository's name; the user sets one with
// session.sh setting pr-abbrev ABBR --repo DIR (epic.sh show gives it as pr_abbrevs). Two repositories
// with the same short name get unique ones: a letter more for the later one; a short name of the user wins.

/** The domain parts that a name drops at its start and at its end ("br-com-example-site" is "example-site"). */
const LEADING = new Set(['com', 'br', 'io']);
const TRAILING = new Set(['com', 'br', 'io', 'org', 'net']);

const wordsOf = (name: string): string[] => name.toLowerCase().split(/[-._]+/).map((w) => w.replace(/[^a-z0-9]/g, '')).filter(Boolean);

/** The default short name of a repository: the initials of its words, 2 or 3 letters; one word gives its first 2 letters. */
export function defaultAbbrev(name: string): string {
  const words = wordsOf(name);
  while (words.length > 1 && LEADING.has(words[0] ?? '')) words.shift();
  while (words.length > 1 && TRAILING.has(words.at(-1) ?? '')) words.pop();
  if (!words.length) return 'r';
  if (words.length === 1) return (words[0] ?? '').slice(0, 2);
  return words.slice(0, 3).map((w) => w[0]).join('');
}

/** The short names of the repositories: by slug ("owner/name", or a name alone), and the ones made unique. */
export interface Abbrevs {
  readonly of: ReadonlyMap<string, string>;
  /** "dsk for acme/dev-skills (ds is taken)", for the notes of the screen. */
  readonly changed: readonly string[];
}

const nameOf = (slug: string): string => slug.slice(slug.indexOf('/') + 1);

/**
 * The short name of each slug. user: the short names that the user set, by repository name; they win and stay
 * as they are. The rest in the order of their slug: a short name that is taken gets the next letters of the
 * repository's name, then a number, until it is unique.
 */
export function abbrevs(slugs: readonly string[], user: Readonly<Record<string, string>> = {}): Abbrevs {
  const of = new Map<string, string>();
  const changed: string[] = [];
  const all = [...new Set(slugs.filter(Boolean))].sort();
  const taken = new Set<string>();
  for (const s of all) {
    const own = user[nameOf(s)];
    if (own) { of.set(s, own); taken.add(own); }
  }
  for (const s of all) {
    if (of.has(s)) continue;
    const base = defaultAbbrev(nameOf(s));
    let abbr = base;
    if (taken.has(abbr)) {
      const words = wordsOf(nameOf(s));
      const letters = [...(words.at(-1) ?? '').slice(1), ...words.slice(0, -1).join('')];
      abbr = letters.map((c) => base + c).find((a) => !taken.has(a)) ?? '';
      for (let n = 2; !abbr; n += 1) if (!taken.has(`${base}${n}`)) abbr = `${base}${n}`;
      changed.push(`${abbr} for ${s} (${base} is taken)`);
    }
    of.set(s, abbr);
    taken.add(abbr);
  }
  return {of, changed};
}
