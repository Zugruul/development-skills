// The footer's view stamp is drawn in local time, as every other time of the panel (clockText):
// a UTC stamp beside local "last" lines made the view look hours newer than its own events.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {clockText} from '../src/model/stats.js';
import {statusParts} from '../src/model/targets-cells.js';

process.env.TZ = 'America/Sao_Paulo'; // UTC-3, no daylight saving time

const facts = {needs: 0, alertsOrMore: false, filter: '', filterEditing: false, writtenAt: '2026-12-07T20:08:16.000Z', facts: 'facts 1m'};
const viewText = (): string => statusParts(facts).map((p) => p.text).join('');

test('the footer view stamp is local time, with seconds', () => {
  assert.match(viewText(), /view 17:08:16 · facts 1m/);
  assert.doesNotMatch(viewText(), /20:08:16/);
});

test('the footer view stamp and a lane line agree on the clock', () => {
  assert.equal(viewText().match(/view (\d\d:\d\d):\d\d/)?.[1], clockText('2026-12-07T20:08:16Z', false));
});
