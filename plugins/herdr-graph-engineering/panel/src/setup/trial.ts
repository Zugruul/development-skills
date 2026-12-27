// The trial of a definition with no user: it goes through each step with the invented values of the definition,
// a stand-in for the checks, no browser, no clipboard and no file. It gives the text screens.

import type {Definition} from './definition.js';
import {screen, textOf} from './screen.js';
import {Setup, type Answer, type Ended, type Ports} from './setup.js';

export interface TrialOptions {
  readonly columns: number;
  readonly rows: number;
  /** The check of this step is not good the first time, and names the step `to`. */
  readonly bad?: {readonly step: number; readonly to?: number};
}
/** The ports of a trial: nothing leaves. tell gets what would open or be copied. */
export function standIns(def: Definition, tell: (line: string) => void, end: Ports['end'], bad?: TrialOptions['bad']): Ports {
  let left = bad ? 1 : 0;
  const command = (n: number): Ended => {
    const c = def.steps[n - 1]?.command;
    tell(`WOULD OPEN THE COMMAND ${c?.cmd ?? c?.script ?? ''}${c?.on ? ` on ${c.on}` : ''}`);
    return n === bad?.step && !def.steps[n - 1]?.check && left-- > 0 ? {step: n, state: 'failed', code: 1} : {step: n, state: 'done', code: 0};
  };
  return {
    hand: command,
    save: () => '',
    check: (c): Answer => {
      const n = def.steps.findIndex((s) => s.check === c) + 1;
      if (n === bad?.step && left-- > 0) return {ok: false, say: 'TRIAL: the stand-in says that this is not good.', ...(bad.to ? {step: bad.to} : {})};
      return {ok: true, say: 'TRIAL: the stand-in says that this is good.'};
    },
    open: async (u) => { tell(`WOULD OPEN ${u}`); return 'this is a trial'; },
    copy: async (t) => { tell(`WOULD COPY ${t.replace(/\n/g, ' / ')}`); return false; },
    envFault: () => '',
    envAdd: () => ({ok: true, say: 'TRIAL: nothing was written.'}),
    end,
    valuesFile: '(a trial: nothing is saved)',
  };
}
export const invented = (def: Definition, i: number): string => def.steps[i]?.field?.example || `example-value-${i + 1}`;

export async function trial(def: Definition, opt: TrialOptions): Promise<{ok: boolean; lines: string[]}> {
  const lines: string[] = [];
  let ended = '';
  const s = new Setup(def, standIns(def, (l) => lines.push(l), (how) => { ended = how; }, opt.bad));
  const show = (what: string): void => { lines.push('', `--- ${what} ---`, ...screen(s, opt.columns, opt.rows).map((l) => textOf(l).trimEnd())); };
  const enter = (): void => s.feed({type: 'key', key: 'enter'});
  /** Puts the choice on an item; false: it is not there. */
  const choose = (id: string): boolean => {
    for (let k = s.items().length; k > 0; k--) { if (s.focused()?.id === id) return true; s.feed({type: 'key', key: 'down'}); }
    return s.focused()?.id === id;
  };
  const paste = (text: string): void => s.feed({type: 'paste', text, more: false});
  const fail = (why: string): {ok: boolean; lines: string[]} => { show('it stopped here'); lines.push('', `TRIAL FAILED: ${why}`); return {ok: false, lines}; };

  let refused = false;
  for (const [i, st] of def.steps.entries()) {
    s.go(i);
    show(`step ${i + 1}: ${st.name}`);
    for (const it of s.items().filter((x) => /^a\d/.test(x.id))) {
      choose(it.id);
      enter();
      await new Promise((r) => { setImmediate(r); });
    }
    if (st.field) {
      if (!refused && st.field.pattern) {
        paste('?');
        enter();
        if (s.refused) { refused = true; show('a value with another form is refused'); }
      }
      paste(invented(def, i));
      show('a paste');
    }
    choose(st.command ? 'run' : 'check');
    enter();
    if (s.stateOf(i) !== 'done') {
      show('a check that is not good');
      if (opt.bad?.to && opt.bad.to !== i + 1) {
        if (!choose('fix')) return fail(`step ${i + 1} does not offer step ${opt.bad.to}`);
        enter();
        show(`"Go to step ${opt.bad.to}"`);
        s.go(i);
      }
      choose(st.command && !st.check ? 'run' : 'check');
      enter();
    }
    if (s.stateOf(i) !== 'done') return fail(`step ${i + 1} (${st.name}) does not get done: ${s.point(i)?.say || s.note.text}`);
    for (const q of st.ask) { if (!choose(`ask-${q.id}`)) return fail(`the question "${q.text}" does not show`); enter(); }
  }
  s.go(def.steps.length);
  if (s.focused()?.id !== 'finish') return fail('the set-up has no end');
  enter();
  if (s.page === 'env') { show('the question about the env file'); choose('env-yes'); enter(); }
  show('the end');
  enter();
  if (ended !== 'done') return fail('the last page does not close');
  lines.push('', `TRIAL OK ${def.steps.length} ${def.steps.length === 1 ? 'step' : 'steps'}`);
  return {ok: true, lines};
}
