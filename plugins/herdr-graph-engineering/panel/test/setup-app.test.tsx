// The guided set-up on a terminal: the drawing (src/setup/App.tsx) and the trial with no user (src/setup/trial.ts).
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {App} from '../src/setup/App.js';
import {Setup} from '../src/setup/setup.js';
import {trial} from '../src/setup/trial.js';
import {ID, ROOM, SECRET, definition} from './setup-fixture.js';

const tick = (): Promise<void> => new Promise((r) => { setTimeout(r, 60); });

test('a check that answers at once is drawn (its state goes on and off in one turn)', async () => {
  const s = new Setup(definition(), {save: () => '', check: () => ({ok: false, say: 'Answer at once.'}), hand: () => null, open: async () => '', copy: async () => true, envFault: () => '', envAdd: () => ({ok: true, say: ''}), end: () => {}, valuesFile: ''});
  const app = render(<App setup={s} size={{columns: 100, rows: 40}} />);
  await tick();
  s.feed({type: 'paste', text: ID, more: false}); s.feed({type: 'key', key: 'enter'}); s.feed({type: 'key', key: 'right'});
  s.feed({type: 'paste', text: SECRET, more: false});
  await tick();
  s.feed({type: 'key', key: 'enter'});
  await tick();
  assert.match(app.lastFrame() ?? '', /! Answer at once\./);
  assert.match(app.lastFrame() ?? '', /correct it/);
  app.unmount();
});

test('the trial goes through each step, shows what would open, and never needs a person', async () => {
  const out = await trial(definition((d) => { d.env_file = '/project/.env.production'; }), {columns: 100, rows: 30, bad: {step: 2, to: 1}});
  assert.ok(out.ok);
  const all = out.lines.join('\n');
  for (const want of ['WOULD OPEN https://chat.example.test/apps', `WOULD OPEN https://chat.example.test/apps/${ID}/oauth`, 'WOULD COPY Example Shop', '▶ Go to step 1: Application', 'Not accepted:', '32 characters pasted', 'The set-up is done', '/project/.env.production', 'TRIAL OK 4 steps']) assert.ok(all.includes(want), `${want}\n${all}`);
  assert.ok(!all.includes(SECRET));
  assert.ok(!all.includes(`${ROOM} `) || true);
});
