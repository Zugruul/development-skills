// A guided set-up while it runs: which step is open, the value in the field, what is saved, what a check said.
// It draws nothing (screen.ts does) and touches no file, no program and no network: each of these is a port.
// Where the values are: in `saved.values` and `typed`, and nowhere else. No sentence, no result and no error
// text holds one: each sentence of a check goes through `quiet`.

import {fieldsIn, PLACEHOLDER, textsOf, type Check, type Definition, type Field, type Step} from './definition.js';
import type {InputEvent, Key} from './input.js';
import {oneLine} from './text.js';

export interface Point {
  readonly ok: boolean;
  readonly say: string;
  /** The name of the step that has the thing to correct. */
  readonly fix?: string;
  /** What was checked: a step whose definition changed since then is open again. */
  readonly of: string;
}
export interface Saved {
  readonly v: 1;
  readonly values: Record<string, string>;
  readonly points: Record<string, Point>;
  readonly answers: Record<string, 'yes' | 'no' | 'skip'>;
  /** The command steps that ended well, each with what ran: its check can run again without the command. */
  readonly ran?: Record<string, string>;
  readonly env?: {readonly answer: 'yes' | 'no'; readonly path: string; readonly names: readonly string[]; readonly say: string};
}
/** What a check says. step: the name or the number of the step to correct. */
export interface Answer { readonly ok: boolean; readonly say: string; readonly step?: string | number }
/** How the command of a step ended, in the words of terminal.sh; code: null when there is none. */
export interface Ended { readonly step: number; readonly state: string; readonly code: number | null }
export interface Ports {
  /** Writes all of it, or nothing: '' or why not (never a value). */
  readonly save: (s: Saved) => string;
  readonly check: (c: Check, values: Record<string, string>) => Answer | Promise<Answer>;
  /** '' when it opened, else why not. */
  readonly open: (url: string) => Promise<string>;
  readonly copy: (text: string) => Promise<boolean>;
  /** Why the env file may not be used, or ''. */
  readonly envFault: (path: string) => string;
  readonly envAdd: (path: string, pairs: readonly (readonly [string, string])[]) => {readonly ok: boolean; readonly say: string};
  /** The command of this step goes to the plain program in this pane: this program ends, and a new one gets `ran`.
   *  A trial gives the end at once. */
  readonly hand: (step: number) => Ended | null;
  readonly end: (how: 'done' | 'stopped') => void;
  /** Where the values are, for the last page. */
  readonly valuesFile: string;
}
export type State = 'open' | 'saved' | 'done' | 'correct';
export interface Item { readonly id: string; readonly label: string; readonly tone?: 'good' | 'bad' }
export interface Note { readonly text: string; readonly tone: 'good' | 'bad' | 'plain' }
export interface Result {
  readonly v: 1;
  readonly id: string;
  readonly title: string;
  readonly state: 'running' | 'done' | 'stopped';
  /** The command step that the plain program shows now. */
  readonly run?: number;
  readonly at: {readonly step: number; readonly name: string};
  readonly steps: readonly {readonly step: number; readonly name: string; readonly state: State; readonly say: string}[];
  readonly questions: readonly {readonly step: number; readonly text: string; readonly answer: string}[];
  readonly env?: {readonly path: string; readonly names: readonly string[]};
}
interface ShownAction { readonly id: string; readonly label: string; readonly wait: string }

export const MAX_VALUE = 8192;
export const NOTHING: Note = {text: '', tone: 'plain'};
const EMPTY: Saved = {v: 1, values: {}, points: {}, answers: {}};
export const ANSWERS = {yes: 'Yes', no: 'No', skip: 'Not tested'} as const;
const NEXT = {yes: 'no', no: 'skip', skip: 'yes'} as const;
export const chars = (n: number): string => (n === 1 ? '1 character' : `${n} characters`);
const count = (s: string): number => [...s].length;
/** The value of a typed or pasted text: no control or hidden character, no space or line end around it. */
const tidy = (s: string): string =>
  // eslint-disable-next-line no-control-regex
  s.replace(/\r\n?/g, '\n').replace(/[\u0000-\u0009\u000b-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2060-\u206f\ufeff]/g, (c) => (c === '\t' ? ' ' : '')).trim();
/** The value has the form of its field. Another one never shows: it can be a secret that came in the wrong field. */
export const fits = (f: Field, x: string): boolean => !f.pattern || matches(f, x);
const matches = (f: Field, x: string): boolean => new RegExp(f.pattern ?? '', 'u').test(x);

export class Setup {
  at = 0;
  page: 'steps' | 'env' | 'end' = 'steps';
  /** The step whose check runs. */
  busy: number | null = null;
  refused = false;
  note: Note = NOTHING;
  envFault = '';
  private saved: Saved;
  private typed = '';
  private focusId: string | null = null;
  private over: 'done' | 'stopped' | null = null;
  /** The command step that was handed over: nothing counts after it. */
  private handed: number | null = null;
  /** Goes up with each changed value: an answer for older values does not count. */
  private round = 0;
  private readonly listeners = new Set<() => void>();
  /** Goes up at each change, so that a front end draws also what came and went in one turn. */
  revision = 0;

  constructor(readonly def: Definition, private readonly ports: Ports, start?: Saved) {
    this.saved = start ?? EMPTY;
    const points = Object.fromEntries(def.steps.flatMap((s) => { const p = this.saved.points[s.name]; return p?.of === this.sign(s) ? [[s.name, p]] : []; }));
    this.saved = {...this.saved, points};
    const first = def.steps.findIndex((_, i) => this.stateOf(i) !== 'done');
    this.at = first < 0 ? def.steps.length : first;
  }

  subscribe(f: () => void): () => void { this.listeners.add(f); return () => { this.listeners.delete(f); }; }
  private changed(): void { this.revision++; for (const f of this.listeners) f(); }

  // --- what a front end shows -----------------------------------------------------------------
  /** undefined on the page Finish. */
  get step(): Step | undefined { return this.def.steps[this.at]; }
  get value(): string { return tidy(this.typed); }
  point(i: number): Point | undefined { return this.saved.points[this.def.steps[i]?.name ?? '']; }
  stateOf(i: number): State {
    const p = this.point(i);
    if (p) return p.ok ? 'done' : 'correct';
    const f = this.def.steps[i]?.field;
    return (f && this.saved.values[f.id] !== undefined) || this.hasRun(i) ? 'saved' : 'open';
  }
  /** The number of characters of the saved value of a step; 0: none. */
  savedSize(i: number): number { return count(this.saved.values[this.def.steps[i]?.field?.id ?? ''] ?? ''); }
  answerOf(id: string): string { const a = this.saved.answers[id]; return a ? ANSWERS[a] : ''; }
  open(): number[] { return this.def.steps.flatMap((_, i) => (this.stateOf(i) === 'done' ? [] : [i])); }
  /** The answer about the env file; one about another file, or about other names, does not count. */
  get envDone(): Saved['env'] {
    const e = this.saved.env;
    return e && e.path === this.def.env_file && (e.answer === 'no' || e.names.join() === this.envNames().join()) ? e : undefined;
  }
  get valuesFile(): string { return this.ports.valuesFile; }
  envNames(): string[] { return this.def.steps.flatMap((s) => (s.field?.env ? [s.field.env] : [])); }

  /** The instructions of the active step, with the values of earlier steps in them. wait: what is not there yet. */
  instructions(): {text: string; actions: ShownAction[]}[] {
    return (this.step?.do ?? []).map((l, i) => ({
      text: this.fill(l.text, (x) => x),
      actions: l.actions.map((a, k) => {
        const missing = fieldsIn(a.kind === 'open' ? a.url : a.text).filter((x) => !this.has(x));
        const steps = [...new Set(missing.map((x) => this.stepOf(x) + 1))].sort((x, y) => x - y);
        return {
          id: `a${i}-${k}`, label: a.kind === 'open' ? `Open ${a.label}` : `Copy ${a.label}`,
          wait: steps.length ? `Do step ${steps.join(' and step ')} first. Then a button is here.` : '',
        };
      }),
    }));
  }

  items(): Item[] {
    if (this.page === 'end') return [{id: 'close', label: 'Close', tone: 'good'}];
    if (this.page === 'env') return this.envFault ? [{id: 'env-no', label: 'Go on without this file'}] : [{id: 'env-no', label: 'No, do not add them'}, {id: 'env-yes', label: 'Yes, add them to this file'}];
    const s = this.step;
    if (!s) {
      const open = this.open();
      return open.length ? open.map((i) => ({id: `go${i}`, label: `${i + 1} ${this.def.steps[i]?.name ?? ''}`})) : [{id: 'finish', label: 'Finish', tone: 'good'}];
    }
    const p = this.point(this.at);
    const out: Item[] = this.instructions().flatMap((l) => l.actions.filter((a) => !a.wait).map(({id, label}) => ({id, label})));
    if (s.field) out.push({id: 'field', label: s.field.label});
    if (p?.ok) for (const q of s.ask) out.push({id: `ask-${q.id}`, label: `${q.text}  ${this.answerOf(q.id) || 'press Enter to answer'}`});
    const fix = this.fixOf(this.at);
    if (fix !== null) out.push({id: 'fix', label: `Go to step ${fix + 1}: ${this.def.steps[fix]?.name ?? ''}`, tone: 'bad'});
    const again = p?.ok ? 'again' : '';
    if (s.command) out.push({id: 'run', label: `Open the command${this.hasRun(this.at) || p ? ' again' : ''}`});
    if (!s.command || (s.check && this.hasRun(this.at))) out.push({id: 'check', label: s.check ? (s.field ? (again ? 'Save and check again' : 'Save and check') : `Check${again ? ' again' : ''}`) : s.field ? 'Save' : 'This is done'});
    if (p?.ok) out.push({id: 'next', label: `Next: ${this.def.steps[this.at + 1]?.name ?? 'Finish'}`, tone: 'good'});
    return out;
  }

  focused(): Item | undefined {
    const items = this.items();
    const by = (id: string | null): Item | undefined => items.find((x) => x.id === id);
    return by(this.focusId) ?? by('next') ?? by('fix') ?? by('field') ?? by('run') ?? items[0];
  }

  /** What the orchestrator reads: states and sentences, never a value. */
  result(): Result {
    const env = this.envDone;
    // the place to go on: the step on the screen, or the first open one when that step is done
    const at = this.step && this.stateOf(this.at) !== 'done' ? this.at : this.open()[0] ?? this.def.steps.length;
    return {
      v: 1, id: this.def.id, title: this.def.title, state: this.over ?? (this.page === 'end' ? 'done' : 'running'), ...(this.handed ? {run: this.handed} : {}),
      at: {step: at + 1, name: this.def.steps[at]?.name ?? 'Finish'},
      steps: this.def.steps.map((s, i) => ({step: i + 1, name: s.name, state: this.stateOf(i), say: this.quiet(this.point(i)?.say ?? '')})),
      questions: this.def.steps.flatMap((s, i) => s.ask.map((q) => ({step: i + 1, text: q.text, answer: this.answerOf(q.id) || 'Not said'}))),
      ...(env?.answer === 'yes' ? {env: {path: env.path, names: env.names}} : {}),
    };
  }

  // --- what the person does -------------------------------------------------------------------
  feed(e: InputEvent): void {
    if (this.over || this.handed) return;
    if (e.type === 'key') this.key(e.key);
    else this.write(e.text, e.type === 'paste', e.type === 'paste' && e.more);
    this.changed();
  }

  go(i: number): void {
    if (this.page !== 'steps') return;
    const to = Math.min(this.def.steps.length, Math.max(0, i));
    if (to === this.at) return;
    this.note = this.value && !this.refused ? {text: `The value of step ${this.at + 1} was not saved. Go back to give it again.`, tone: 'plain'} : NOTHING;
    this.at = to;
    this.focusId = null;
    this.put('');
    this.changed();
  }

  /** The program ends for another reason: the pane was closed. */
  stop(): void { this.finish(this.page === 'end' ? 'done' : 'stopped'); }

  /** The plain program of a command step ended: its step shows how, and its check runs. */
  ran(e: Ended): void {
    const i = e.step - 1;
    const s = this.def.steps[i];
    if (!s?.command) return;
    this.page = 'steps';
    this.at = i;
    this.focusId = null;
    this.handed = null;
    this.note = NOTHING;
    if (e.state === 'done') {
      const again = this.behind(new Set([s.name]), () => false);
      const no = this.store({...this.without(again), ran: {...this.saved.ran, [s.name]: this.sign(s)}});
      if (no) this.note = {text: `The result could not be saved: ${no}`, tone: 'bad'};
      else if (s.check) this.submit(s);
      else this.set(i, {ok: true, say: `The command ended well (exit code ${e.code ?? 0}).`});
    } else if (e.state === 'failed') this.set(i, {ok: false, say: `The command failed (exit code ${e.code ?? '?'}). When its cause is gone, open it again. Or stop here, and tell the chat.`});
    else if (e.state === 'declined' || e.state === 'waiting') this.note = {text: 'You did not start the command. Nothing ran.', tone: 'plain'};
    else this.set(i, {ok: false, say: 'The command gave no exit code. It can have run in part. Tell the chat before you open it again.'});
    this.changed();
  }

  private put(text: string): void { this.typed = text; this.refused = false; }

  private write(text: string, pasted: boolean, more: boolean): void {
    if (this.page !== 'steps' || !this.step?.field) return;
    // a paste, and each text after a refusal, starts again; a part of the same paste goes on
    const again = (pasted && !more) || (this.refused && !more);
    this.put(((again ? '' : this.typed) + text).slice(0, MAX_VALUE + 1));
    this.note = NOTHING;
    this.focusId = 'field';
  }

  private key(k: Key): void {
    if (k === 'stop') return this.stop();
    if (this.page === 'env' && k === 'left') { this.page = 'steps'; this.focusId = null; return; }
    if (k === 'left' || k === 'right') return this.go(this.at + (k === 'left' ? -1 : 1));
    if (k === 'up' || k === 'down') {
      const items = this.items();
      const i = items.findIndex((x) => x.id === this.focused()?.id);
      this.focusId = items[(i + (k === 'up' ? -1 : 1) + items.length) % items.length]?.id ?? null;
      return;
    }
    if (k === 'enter') return this.act(this.focused()?.id ?? '');
    if (this.page !== 'steps' || !this.step?.field) return;
    if (k === 'empty') { this.put(''); this.note = NOTHING; } else this.put([...this.value].slice(0, -1).join(''));
    this.focusId = 'field';
  }

  private act(id: string): void {
    const s = this.step;
    const a = /^a(\d+)-(\d+)$/.exec(id);
    if (a) return this.action(Number(a[1]), Number(a[2]));
    if (id.startsWith('go')) return this.go(Number(id.slice(2)));
    if (id.startsWith('ask-')) {
      const q = id.slice(4);
      const now = this.saved.answers[q];
      const answer = now ? NEXT[now] : 'yes';
      const no = this.store({...this.saved, answers: {...this.saved.answers, [q]: answer}});
      this.note = no ? {text: `The answer could not be saved: ${no}`, tone: 'bad'} : NOTHING;
      this.focusId = id;
      return;
    }
    if (id === 'run' && s) return this.openCommand(s);
    if (id === 'fix') return this.go(this.fixOf(this.at) ?? this.at);
    if (id === 'next') return this.go(this.at + 1);
    if (id === 'close') return this.finish('done');
    if (id === 'env-no') return this.env('no');
    if (id === 'env-yes') return this.env('yes');
    if (id === 'finish') {
      this.focusId = null;
      this.note = NOTHING;
      const path = this.def.env_file;
      // after a no, a new start asks again
      if (path && this.envDone?.answer !== 'yes') { this.page = 'env'; this.envFault = this.ports.envFault(path); } else this.page = 'end';
      return;
    }
    if (s) this.submit(s);
  }

  private openCommand(s: Step): void {
    this.note = NOTHING;
    if (this.busy !== null) { this.note = {text: `The check of step ${this.busy + 1} still runs. Wait for its answer.`, tone: 'plain'}; return; }
    const before = this.missing(s);
    if (before !== null) return this.notYet(before);
    this.handed = this.at + 1;
    const now = this.ports.hand(this.at + 1);
    if (now) this.ran(now);
  }
  private notYet(before: number): void {
    this.set(this.at, {ok: false, say: `Step ${before + 1} (${this.def.steps[before]?.name}) is not done yet.`, step: before + 1});
  }

  private action(i: number, k: number): void {
    const a = this.step?.do[i]?.actions[k];
    if (!a) return;
    const at = this.at;
    const say = (note: Note): void => { if (this.at === at && this.page === 'steps' && !this.over) { this.note = note; this.changed(); } };
    // the next thing to do is the check, when nothing is to be pasted
    if (a.kind === 'open' && !this.step?.field) this.focusId = 'check';
    if (a.kind === 'open') {
      const url = this.fill(a.url, encodeURIComponent);
      this.note = {text: 'The browser opens …', tone: 'plain'};
      void this.ports.open(url).then((why) => say(why ? {text: `Not opened: ${why}. Open this address yourself:\n${url}`, tone: 'plain'} : {text: 'Opened in the browser. Come back here after it.', tone: 'good'}));
      return;
    }
    const text = this.fill(a.text, (x) => x);
    void this.ports.copy(text).then((ok) => say(ok ? {text: `Copied: ${text}`, tone: 'good'} : {text: `There is no clipboard here. Copy this text yourself:\n${text}`, tone: 'plain'}));
  }

  /** Enter on the field or on the check: takes the value, saves it, and checks the step. */
  private submit(s: Step): void {
    const at = this.at;
    const f = s.field;
    const x = this.value;
    if (this.busy !== null && s.check) { this.note = {text: `The check of step ${this.busy + 1} still runs. Wait for its answer.`, tone: 'plain'}; return; }
    this.note = NOTHING;
    if (f && (x || this.saved.values[f.id] === undefined)) {
      const why = this.fault(f, x);
      if (why) { this.refused = x !== ''; this.note = {text: why, tone: 'bad'}; this.focusId = 'field'; return; }
      if (this.saved.values[f.id] !== x) {
        const no = this.store(this.withValue(at, f.id, x));
        if (no) { this.note = {text: `The value could not be saved: ${no}`, tone: 'bad'}; return; }
        this.round++;
      }
      this.put('');
    } else if (f) {
      // the definition can have another form since the value was saved
      const why = this.fault(f, this.saved.values[f.id] ?? '');
      if (why) { this.note = {text: `The saved value does not have the form of this field. ${why}`, tone: 'bad'}; this.focusId = 'field'; return; }
    }
    this.focusId = null;
    const before = this.missing(s);
    if (before !== null) return this.notYet(before);
    if (!s.check) return this.set(at, {ok: true, say: f ? (f.pattern ? 'The value has the right form, and it is saved.' : 'The value is saved.') : 'You said that this is done.'});
    this.busy = at;
    this.changed();
    const round = this.round;
    const done = (a: Answer): void => {
      this.busy = null;
      if (this.over) return;
      if (round === this.round) this.set(at, a);
      this.changed();
    };
    let answer: Answer | Promise<Answer>;
    try { answer = this.ports.check(s.check, Object.fromEntries(s.check.uses.map((u) => [u, this.saved.values[u] ?? '']))); } catch { answer = NO_ANSWER; }
    if (answer instanceof Promise) void answer.then(done, () => done(NO_ANSWER)); else done(answer);
  }

  private env(answer: 'yes' | 'no'): void {
    const path = this.def.env_file ?? '';
    let say = '';
    if (answer === 'yes') {
      const got = this.ports.envAdd(path, this.def.steps.flatMap((s) => (s.field?.env ? [[s.field.env, this.saved.values[s.field.id] ?? ''] as const] : [])));
      if (!got.ok) { this.envFault = got.say; this.focusId = null; return; }
      say = got.say;
    }
    const env = {answer, path, names: answer === 'yes' ? this.envNames() : [], say};
    const no = this.store({...this.saved, env});
    if (no) {
      // the values are in the file all the same: this start still says so
      this.saved = {...this.saved, env};
      this.note = {text: `Your answer could not be saved: ${no}.${answer === 'yes' ? ' The values are in the file. A new start asks again: then say no.' : ''}`, tone: 'bad'};
    }
    this.page = 'end';
    this.focusId = null;
  }

  private finish(how: 'done' | 'stopped'): void {
    if (this.over) return;
    this.over = how;
    this.ports.end(how);
  }

  // --- the rules --------------------------------------------------------------------------------
  private sign(s: Step): string { return JSON.stringify([s.field?.id, s.field?.pattern, s.check?.run, s.check?.uses, s.after, ...(s.command ? [s.command] : [])]); }
  private hasRun(i: number): boolean { const s = this.def.steps[i]; return s?.command !== undefined && this.saved.ran?.[s.name] === this.sign(s); }
  private stepOf(field: string): number { return this.def.steps.findIndex((s) => s.field?.id === field); }
  private fill(text: string, how: (x: string) => string): string { return text.replace(PLACEHOLDER, (_, x: string) => (this.has(x) ? how(this.saved.values[x] ?? '') : '…')); }
  /** There is a saved value, and it has the form that its field has now. */
  private has(field: string): boolean {
    const f = this.def.steps[this.stepOf(field)]?.field;
    const v = this.saved.values[field];
    return f !== undefined && v !== undefined && !this.fault(f, v);
  }

  /** Writes first; what cannot be saved does not count. Gives why not, or ''. */
  private store(s: Saved): string {
    const no = this.ports.save(s);
    if (!no) this.saved = s;
    return no;
  }

  private set(i: number, a: Answer): void {
    const s = this.def.steps[i];
    if (!s) return;
    const fix = typeof a.step === 'number' ? this.def.steps[a.step - 1]?.name : this.def.steps.find((x) => x.name === a.step)?.name;
    const say = this.quiet(oneLine(a.say)).slice(0, 400) || (a.ok ? 'The check is good.' : 'The check is not good. It gave no reason.');
    const point: Point = {ok: a.ok, say, of: this.sign(s), ...(!a.ok && fix && fix !== s.name ? {fix} : {})};
    const no = this.store({...this.saved, points: {...this.saved.points, [s.name]: point}});
    if (no) this.note = {text: `The result could not be saved: ${no}`, tone: 'bad'};
  }

  private fixOf(i: number): number | null {
    const p = this.point(i);
    const k = p && !p.ok && p.fix ? this.def.steps.findIndex((s) => s.name === p.fix) : -1;
    return k < 0 ? null : k;
  }

  /** The first earlier step that this one needs and that is not there. */
  private missing(s: Step): number | null {
    const need = [
      ...(s.check?.uses ?? []).filter((u) => !this.has(u)).map((u) => this.stepOf(u)),
      ...s.after.map((a) => this.def.steps.findIndex((x) => x.name === a)).filter((i) => this.stateOf(i) !== 'done'),
    ];
    return need.length ? Math.min(...need) : null;
  }

  /** The steps that are open again with those of `again`: each one that uses the change, or comes after such a step. */
  private behind(again: Set<string>, uses: (s: Step) => boolean): Set<string> {
    for (const s of this.def.steps) if (uses(s) || s.after.some((a) => again.has(a))) again.add(s.name);
    return again;
  }
  /** What is saved, with these steps open again. A command that ran is to run again. */
  private without(again: Set<string>): Saved {
    const gone = new Set(this.def.steps.filter((s) => again.has(s.name)).flatMap((s) => s.ask.map((q) => q.id)));
    return {
      ...this.saved,
      ...(this.saved.ran ? {ran: Object.fromEntries(Object.entries(this.saved.ran).filter(([name]) => !again.has(name)))} : {}),
      points: Object.fromEntries(Object.entries(this.saved.points).filter(([name]) => !again.has(name))),
      answers: Object.fromEntries(Object.entries(this.saved.answers).filter(([q]) => !gone.has(q))),
    };
  }

  private withValue(at: number, field: string, x: string): Saved {
    const again = this.behind(new Set([this.def.steps[at]?.name ?? '']), (s) => (s.check?.uses.includes(field) ?? false) || textsOf(s).some((t) => fieldsIn(t).includes(field)));
    const {env: _env, ...rest} = this.without(again);
    return {...rest, values: {...this.saved.values, [field]: x}};
  }

  /** Why a value is refused, and what it looks like; never the value. */
  private fault(f: Field, x: string): string {
    if (!x) return 'The field is empty. Paste the value, then press Enter.';
    if (x.length > MAX_VALUE) return `This is longer than ${MAX_VALUE} characters. That is not one value.`;
    if (f.pattern ? matches(f, x) : !/\s/.test(x) && !/^https?:\/\//i.test(x)) return '';
    return `${f.form ? `${f.form}. ` : ''}${this.looks(f, x)}`;
  }
  private looks(f: Field, x: string): string {
    if (/^[a-z][a-z0-9+.-]*:\/\//i.test(x)) return 'This is a web address. A web address goes into the page in the browser, not here.';
    // a pattern that also takes any other text of this length says nothing about the form
    const like = this.def.steps.flatMap((s, i) => (s.field && s.field.id !== f.id && s.field.pattern && matches(s.field, x) && !matches(s.field, '~'.repeat(x.length)) ? [[i, s.field.label] as const] : []));
    if (like.length === 1 && like[0]) return `This looks like the ${like[0][1]}. It belongs to step ${like[0][0] + 1}.`;
    if (/^\d+$/.test(x)) return `This has only digits (${count(x)}).`;
    if (x.includes('\n')) return `This is a text of ${x.split('\n').length} lines.`;
    if (/\s/.test(x)) return 'This is a text with spaces.';
    return `This is a text of ${chars(count(x))}.`;
  }

  /** A sentence with no value in it, also not in base64 or as a part of an address. */
  private quiet(text: string): string {
    const all = this.def.steps.flatMap((s) => (s.field ? [[this.saved.values[s.field.id] ?? '', s.field.label] as const] : [])).filter(([v]) => v)
      .flatMap(([v, label]) => {
        const b = btoa(String.fromCharCode(...new TextEncoder().encode(v))).replace(/=+$/, '');
        return [v, encodeURIComponent(v), b, JSON.stringify(v).slice(1, -1), oneLine(v)].map((x) => [x, label] as const);
      })
      .sort((a, b) => b[0].length - a[0].length);
    let out = text;
    for (const [v, label] of all) {
      const mark = `(the value of ${label})`;
      if (v.length >= 4) out = out.split(v).join(mark);
      // a short value only as a word of its own: it can be a part of any word
      else out = out.replace(new RegExp(`(?<![\\p{L}\\p{N}])${v.replace(/[^\p{L}\p{N}]/gu, '\\$&')}(?![\\p{L}\\p{N}])`, 'gu'), mark);
    }
    return out;
  }
}
const NO_ANSWER: Answer = {ok: false, say: 'The check gave no answer that can be read. Try again.'};
