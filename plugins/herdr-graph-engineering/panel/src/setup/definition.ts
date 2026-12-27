// The definition of a guided set-up: what the orchestrator writes in one file, checked as a whole before the
// user sees it. It holds no code and no value of the user. references/guided-setup.md explains each word.
// Its texts can come from a web page, so each one is cleaned here, and only here.

import {manyLines, oneLine} from './text.js';

export type Action =
  | {readonly kind: 'open'; readonly label: string; readonly url: string}
  | {readonly kind: 'copy'; readonly label: string; readonly text: string};
export interface Instruction { readonly text: string; readonly actions: readonly Action[] }
export interface Field {
  readonly id: string;
  readonly label: string;
  /** A secret never shows, and it goes into no address, no copy and no text. */
  readonly secret: boolean;
  readonly env?: string;
  readonly pattern?: string;
  /** What the pattern means, as a sentence with no point at its end. */
  readonly form?: string;
  /** An invented value, for the trial. */
  readonly example?: string;
}
export interface Check {
  readonly run: readonly string[];
  /** The fields whose values the check gets. */
  readonly uses: readonly string[];
  readonly give: 'stdin' | 'env';
  readonly seconds: number;
  readonly busy: string;
}
export interface Question { readonly id: string; readonly text: string }
/** One command that only the user starts. scripts/terminal.sh shows it, checks it and runs it; its words are the options
 *  of `terminal.sh add`, so that script alone says which value is good. */
export interface Command {
  readonly cmd?: string;
  /** A bash file, whose whole text shows. */
  readonly script?: string;
  readonly does: string;
  /** The folder; without it: the folder of the definition. */
  readonly cwd?: string;
  /** The ssh name of another computer. */
  readonly on?: string;
  /** The word that starts it, for what cannot be undone. */
  readonly confirm?: string;
  /** What the user types there, in words. */
  readonly types?: string;
  /** Files that the command uses: a change of one is shown. */
  readonly watch?: readonly string[];
}
export interface Step {
  readonly name: string;
  readonly why: string;
  readonly do: readonly Instruction[];
  readonly field?: Field;
  readonly check?: Check;
  readonly command?: Command;
  /** The names of earlier steps that must be done first, although no value of them is used. */
  readonly after: readonly string[];
  readonly ask: readonly Question[];
}
export interface Definition {
  readonly id: string;
  readonly title: string;
  readonly note: string;
  readonly steps: readonly Step[];
  readonly env_file?: string;
  readonly values_file?: string;
}
/** at: the place as a path of yq (.steps[0].field), so the script can add the number of the line. */
export interface Fault { readonly at: string; readonly say: string }

export const PLACEHOLDER = /\{([a-z][a-z0-9_]*)\}/g;
export const fieldsIn = (text: string): string[] => [...text.matchAll(PLACEHOLDER)].map((m) => m[1] as string);
/** The texts of a step that can name a value. */
export const textsOf = (s: Step): string[] =>
  s.do.flatMap((i) => [i.text, ...i.actions.map((a) => (a.kind === 'open' ? a.url : a.text))]);

type Raw = Record<string, unknown>;
const isObject = (x: unknown): x is Raw => typeof x === 'object' && x !== null && !Array.isArray(x);
const PASSWORD_PROGRAM = /(^|[\s;&|(/])(sudo|su|doas|pkexec|runas)([\s;&|)]|$)/;

export function readDefinition(raw: unknown): {ok: true; def: Definition} | {ok: false; faults: Fault[]} {
  const faults: Fault[] = [];
  const bad = (at: string, say: string): void => { faults.push({at, say}); };
  if (!isObject(raw)) return {ok: false, faults: [{at: '.', say: 'the definition must be an object with "id", "title" and "steps"'}]};

  /** A text of o[key]; '' and a fault when it is not there but needed, or no text. */
  const text = (o: Raw, key: string, at: string, who: string, max: number, needed: boolean, lines = false): string => {
    const v = o[key];
    if (v === undefined || v === null) {
      if (needed) bad(at || '.', `${who}"${key}" is missing`);
      return '';
    }
    if (typeof v !== 'string') { bad(`${at}.${key}`, `${who}"${key}" must be a text`); return ''; }
    const t = lines ? manyLines(v) : oneLine(v);
    if (!t && needed) bad(`${at}.${key}`, `${who}"${key}" is empty`);
    if (t.length > max) bad(`${at}.${key}`, `${who}"${key}" is longer than ${max} characters`);
    return t;
  };
  const known = (o: Raw, words: readonly string[], at: string, who: string): void => {
    for (const k of Object.keys(o)) {
      const name = oneLine(k).slice(0, 40);
      if (!words.includes(k)) bad(/^[A-Za-z_][A-Za-z0-9_]*$/.test(k) ? `${at}.${k}` : at || '.', `${who}"${name}" is not known here. Known: ${words.join(', ')}`);
    }
  };
  const list = (o: Raw, key: string, at: string, who: string): unknown[] => {
    const v = o[key];
    if (v === undefined || v === null) return [];
    if (!Array.isArray(v)) { bad(`${at}.${key}`, `${who}"${key}" must be a list`); return []; }
    return v;
  };

  known(raw, ['id', 'title', 'note', 'steps', 'env_file', 'values_file'], '', '');
  const id = text(raw, 'id', '', '', 40, true);
  if (id && !/^[a-z0-9][a-z0-9-]*$/.test(id)) bad('.id', '"id" can have only small letters, digits and -');
  const title = text(raw, 'title', '', '', 80, true);
  const note = text(raw, 'note', '', '', 100, false);
  const place = (key: 'env_file' | 'values_file'): string => {
    const v = raw[key];
    if (v === undefined) return '';
    // eslint-disable-next-line no-control-regex
    if (typeof v !== 'string' || !v.startsWith('/') || /[\u0000-\u001f\u007f]/.test(v) || v.endsWith('/')) { bad(`.${key}`, `"${key}" must be the full path of a file (it starts with /)`); return ''; }
    return v;
  };
  const envFile = place('env_file');
  const valuesFile = place('values_file');

  const steps: Step[] = [];
  const rawSteps = list(raw, 'steps', '', '');
  if (!rawSteps.length && !faults.some((f) => f.at === '.steps')) bad('steps' in raw ? '.steps' : '.', 'a set-up needs at least one step in "steps"');
  if (rawSteps.length > 30) bad('.steps', 'a set-up can have at most 30 steps');
  /** The fields so far: the id, its step (from 1) and if it is a secret. */
  const fields = new Map<string, {step: number; secret: boolean}>();
  const envNames = new Set<string>();
  const later = new Map<string, number>();
  rawSteps.forEach((s, i) => {
    if (isObject(s) && isObject(s['field']) && typeof s['field']['id'] === 'string' && !later.has(s['field']['id'])) later.set(s['field']['id'], i + 1);
  });

  rawSteps.slice(0, 30).forEach((s, i) => {
    const n = i + 1;
    const at = `.steps[${i}]`;
    if (!isObject(s)) { bad(at, `step ${n} must be an object`); return; }
    const rawName = typeof s['name'] === 'string' ? oneLine(s['name']) : '';
    const who = `step ${n}${rawName ? ` (${rawName})` : ''}`;
    known(s, ['name', 'why', 'do', 'field', 'command', 'check', 'after', 'ask'], at, `${who}: `);
    const name = text(s, 'name', at, `${who}: `, 30, true);
    if (name && steps.some((x) => x.name === name)) bad(`${at}.name`, `${who}: two steps have the name "${name}"`);
    const why = text(s, 'why', at, `${who}: `, 300, false);

    let field: Field | undefined;
    if (s['field'] !== undefined) {
      const f = s['field'];
      const fat = `${at}.field`;
      if (!isObject(f)) bad(fat, `${who}: "field" must be an object (a step has at most one field)`);
      else {
        const w = `${who}, field: `;
        known(f, ['id', 'label', 'secret', 'env', 'pattern', 'form', 'example'], fat, w);
        const fid = text(f, 'id', fat, w, 40, true);
        if (fid && !/^[a-z][a-z0-9_]*$/.test(fid)) bad(`${fat}.id`, `${w}"id" can have only small letters, digits and _, and starts with a letter`);
        const label = text(f, 'label', fat, w, 40, true);
        if (f['secret'] !== undefined && typeof f['secret'] !== 'boolean') bad(`${fat}.secret`, `${w}"secret" must be true or false`);
        const secret = f['secret'] !== false;
        const env = text(f, 'env', fat, w, 80, false);
        if (env && !/^[A-Za-z_][A-Za-z0-9_]*$/.test(env)) bad(`${fat}.env`, `${w}"env" can have only letters, digits and _`);
        else if (env && envNames.has(env)) bad(`${fat}.env`, `${w}two fields have the name ${env} in "env"`);
        if (envFile && !env) bad(f['env'] === undefined ? fat : `${fat}.env`, `${w}"env" is missing: with "env_file", each value needs the name of its variable`);
        envNames.add(env);
        const form = text(f, 'form', fat, w, 120, false).replace(/\.$/, '');
        const pattern = typeof f['pattern'] === 'string' ? f['pattern'] : '';
        const sample = typeof f['example'] === 'string' ? f['example'] : '';
        for (const k of ['pattern', 'example']) if (f[k] !== undefined && typeof f[k] !== 'string') bad(`${fat}.${k}`, `${w}"${k}" must be a text (with quotes)`);
        if (pattern) {
          if (!form) bad(fat, `${w}"form" is missing: say in words what the pattern wants, for example "It has 15 to 20 digits"`);
          let re: RegExp | null = null;
          try { re = new RegExp(pattern, 'u'); } catch { bad(`${fat}.pattern`, `${w}the pattern cannot be read (a regular expression of JavaScript)`); }
          if (!sample) bad(fat, `${w}"example" is missing: an invented value with this form, for the trial`);
          else if (re && !re.test(sample)) bad(`${fat}.example`, `${w}the example does not have the form of the pattern`);
        }
        if (fid && fields.has(fid)) bad(`${fat}.id`, `${w}two fields have the id "${fid}"`);
        else if (fid) fields.set(fid, {step: n, secret});
        field = {id: fid, label, secret, ...(env ? {env} : {}), ...(pattern ? {pattern} : {}), ...(form ? {form} : {}), ...(sample ? {example: sample} : {})};
      }
    }

    /** The values that a text names: each one is there, earlier (or of this step) and no secret. */
    const names = (t: string, tat: string, w: string): void => {
      for (const x of fieldsIn(t)) {
        const f = fields.get(x);
        if (f?.secret) bad(tat, `${w}"${x}" is a secret. A secret never goes into an address, a copy or a text`);
        else if (!f) bad(tat, later.has(x) ? `${w}the field "${x}" comes later, in step ${later.get(x)}` : `${w}no field has the id "${x}"`);
      }
    };
    const todo: Instruction[] = [];
    list(s, 'do', at, `${who}: `).forEach((l, k) => {
      const lat = `${at}.do[${k}]`;
      const w = `${who}, instruction ${k + 1}: `;
      if (!isObject(l)) { bad(lat, `${w}must be an object with "text"`); return; }
      known(l, ['text', 'open', 'copy'], lat, w);
      const t = text(l, 'text', lat, w, 600, true, true);
      names(t, `${lat}.text`, w);
      const actions: Action[] = [];
      for (const kind of ['open', 'copy'] as const) {
        const v = l[kind];
        if (v === undefined) continue;
        (Array.isArray(v) ? v : [v]).forEach((a: unknown, j) => {
          const aat = Array.isArray(v) ? `${lat}.${kind}[${j}]` : `${lat}.${kind}`;
          if (!isObject(a)) { bad(aat, `${w}"${kind}" must be an object with "label" and "${kind === 'open' ? 'url' : 'text'}"`); return; }
          known(a, ['label', kind === 'open' ? 'url' : 'text'], aat, w);
          const label = text(a, 'label', aat, w, 60, true);
          if (kind === 'copy') {
            const c = text(a, 'text', aat, w, 2000, true, true);
            names(c, `${aat}.text`, w);
            actions.push({kind, label, text: c});
            return;
          }
          const url = text(a, 'url', aat, w, 2000, true);
          if (!url) return;
          const why2 = urlFault(url);
          if (why2) bad(`${aat}.url`, w + why2);
          names(url, `${aat}.url`, w);
          actions.push({kind, label, url});
        });
      }
      todo.push({text: t, actions});
    });

    let command: Command | undefined;
    if (s['command'] !== undefined) {
      const c = s['command'];
      const cat = `${at}.command`;
      const w = `${who}, command: `;
      if (s['field'] !== undefined) bad(`${at}.field`, `${who}: a command step has no "field". Take the value in a step of its own`);
      if (!isObject(c)) bad(cat, `${who}: "command" must be an object with "cmd" or "script", and "does"`);
      else {
        known(c, ['cmd', 'script', 'does', 'cwd', 'on', 'confirm', 'types', 'watch'], cat, w);
        const t = (key: string, max: number, needed = false): string => {
          const x = text(c, key, cat, w, max, needed);
          if (fieldsIn(x).some((y) => fields.has(y) || later.has(y))) bad(`${cat}.${key}`, `${w}a value never goes into a command: each program of this computer can see it there`);
          return x;
        };
        const cmd = t('cmd', 4000);
        const script = t('script', 4000);
        if (cmd && script) bad(`${cat}.script`, `${w}"cmd" or "script", not both`);
        if (!cmd && !script) bad(cat, `${w}"cmd" or "script" is missing`);
        const on = t('on', 200);
        if (on && !/^[A-Za-z0-9._@][A-Za-z0-9._@-]*$/.test(on)) bad(`${cat}.on`, `${w}"on" must be one ssh name`);
        const confirm = t('confirm', 40);
        if (confirm && !/^(?![qQ])[A-Za-z0-9_-]+$/.test(confirm)) bad(`${cat}.confirm`, `${w}"confirm" must be one word of letters, digits, - and _, that does not start with q`);
        const watch = list(c, 'watch', cat, w).filter((x, k): x is string => { if (typeof x === 'string' && x) return true; bad(`${cat}.watch[${k}]`, `${w}"watch" must have only paths of files`); return false; });
        const cwd = t('cwd', 4000);
        const types = t('types', 120);
        const does = t('does', 300, true);
        command = {...(cmd ? {cmd} : {}), ...(script ? {script} : {}), does, ...(cwd ? {cwd} : {}), ...(on ? {on} : {}), ...(confirm ? {confirm} : {}), ...(types ? {types} : {}), ...(watch.length ? {watch} : {})};
      }
    }

    let check: Check | undefined;
    if (s['check'] !== undefined) {
      const c = s['check'];
      const cat = `${at}.check`;
      const w = `${who}, check: `;
      if (!isObject(c)) bad(cat, `${w}must be an object with "run"`);
      else {
        known(c, ['run', 'uses', 'give', 'seconds', 'busy'], cat, w);
        const run = c['run'];
        if (!Array.isArray(run) || !run.length || run.some((x) => typeof x !== 'string' || x.includes('\u0000')) || run[0] === '') bad('run' in c ? `${cat}.run` : cat, `${w}"run" must be a list of words: the program, then its arguments. No shell reads it`);
        else {
          if (run.some((x) => fieldsIn(x as string).length)) bad(`${cat}.run`, `${w}a check gets the values by its standard input or its environment, never as arguments`);
          if (run.some((x) => PASSWORD_PROGRAM.test(x as string))) bad(`${cat}.run`, `${w}it can ask for a password of this computer, and a check has no terminal. Make a step with "command" of it`);
        }
        const uses = list(c, 'uses', cat, w).filter((x, k): x is string => {
          if (typeof x === 'string' && fields.has(x)) return true;
          bad(`${cat}.uses[${k}]`, typeof x === 'string' && later.has(x) ? `${w}the field "${x}" comes later, in step ${later.get(x)}` : `${w}no field has the id "${oneLine(String(x))}"`);
          return false;
        });
        const give = c['give'] ?? 'stdin';
        if (give !== 'stdin' && give !== 'env') bad(`${cat}.give`, `${w}"give" must be stdin or env`);
        const seconds = c['seconds'] ?? 30;
        if (typeof seconds !== 'number' || !(seconds >= 1 && seconds <= 300)) bad(`${cat}.seconds`, `${w}"seconds" must be a number from 1 to 300`);
        check = {
          run: (Array.isArray(run) ? run : []) as string[], uses: c['uses'] === undefined && field ? [field.id] : uses,
          give: give === 'env' ? 'env' : 'stdin', seconds: typeof seconds === 'number' ? seconds : 30,
          busy: text(c, 'busy', cat, w, 80, false) || 'The check runs',
        };
      }
    }
    const after = list(s, 'after', at, `${who}: `).flatMap((x, k) => {
      const a = typeof x === 'string' ? oneLine(x) : '';
      if (steps.some((y) => y.name === a)) return [a];
      bad(`${at}.after[${k}]`, `${who}: no earlier step has the name "${a}"`);
      return [];
    });
    const ask = list(s, 'ask', at, `${who}: `).flatMap((x, k): Question[] => {
      const qat = `${at}.ask[${k}]`;
      const w = `${who}, question ${k + 1}: `;
      if (!isObject(x)) { bad(qat, `${w}must be an object with "id" and "text"`); return []; }
      known(x, ['id', 'text'], qat, w);
      const qid = text(x, 'id', qat, w, 40, true);
      if (qid && !/^[a-z][a-z0-9_]*$/.test(qid)) bad(`${qat}.id`, `${w}"id" can have only small letters, digits and _`);
      if (steps.some((y) => y.ask.some((z) => z.id === qid))) bad(`${qat}.id`, `${w}two questions have the id "${qid}"`);
      return [{id: qid, text: text(x, 'text', qat, w, 120, true)}];
    });
    if (new Set(ask.map((q) => q.id)).size < ask.length) bad(`${at}.ask`, `${who}: two questions have one id`);
    if (!todo.length && !field && !check && s['command'] === undefined) bad(at, `${who} has nothing to do: it needs "do", "field", "command" or "check"`);
    steps.push({name, why, do: todo, ...(field ? {field} : {}), ...(command ? {command} : {}), ...(check ? {check} : {}), after, ask});
  });

  if (envFile && !steps.some((s) => s.field)) bad('.env_file', '"env_file" needs at least one field');
  if (faults.length) return {ok: false, faults};
  return {ok: true, def: {id, title, note, steps, ...(envFile ? {env_file: envFile} : {}), ...(valuesFile ? {values_file: valuesFile} : {})}};
}

/** Why an address may not open, or ''. The values of the user can stand only behind the host. */
export function urlFault(url: string): string {
  if (!/^https?:\/\//i.test(url)) return 'the address must start with https:// or http://';
  if (fieldsIn(url.replace(/^https?:\/\/[^/?#]*/i, '')).length < fieldsIn(url).length) return 'a value can stand only in the path of an address, not in its host';
  let u: URL;
  try { u = new URL(url.replace(PLACEHOLDER, 'x')); } catch { return 'the address cannot be read'; }
  if (u.username || u.password) return 'the address must not hold a name or a password';
  if (/[\s"'`<>\\^|]/.test(url)) return 'the address has a character that must be written as %xx';
  return '';
}
