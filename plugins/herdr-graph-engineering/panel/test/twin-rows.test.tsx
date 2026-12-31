// A monitor closed and started again under the same name: the view has two lanes with one name, one
// open and one closed. Their rows need ids of their own: the list draws a row by its id, and React
// leaves old copies of a row on the screen when two rows share one.
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {render} from 'ink-testing-library';
import {laneKey} from '../src/model/derive.js';
import {buildRows, type Row} from '../src/model/rows.js';
import {parseView} from '../src/source/parse-view.js';
import {ListView} from '../src/ui/ListView.js';

const NOW = '2026-12-04T00:20:00Z';
const NAME = 'monitor-help-reports';
const lane = (name: string, section: string, more: object = {}): object =>
  ({view_version: 1, lane: name, repo: '/r/app', root: '/r/app', pattern_name: 'pair', section, base_section: section, state: section, nodes: [], recent: [`2026-12-04T00:00:00Z ${section}`], ...more});
const monitor = (section: string, check: string, more: object = {}): object => lane(NAME, section, {
  pattern_name: 'monitor', ...more,
  monitor: {targets: 'help reports', last_check: `2026-12-04T${check}:00Z`, findings_open: 1, stopped: false, until: {text: 'time 2027-12-04T00:20:00Z', ends_at: '2027-12-04T00:20:00Z', left_s: 31536000}},
});
const CLOSED = monitor('closed', '00:01', {closed: '2026-12-04T00:02:00Z', close_id: '2026-12-04T00:02:00Z-1'});

function rowsOf(entries: readonly object[], width: number, flipped: ReadonlySet<string> = new Set()): Row[] {
  const {lanes} = parseView(JSON.stringify(entries));
  return buildRows({lanes, needs: [], writtenAt: NOW, now: NOW}, {flipped, allClosed: true, filter: '', width});
}
const count = (frame: string | undefined, text: string): number => (frame ?? '').split(text).length - 1;

test('an open lane and a closed one of the same name have rows with ids of their own, also unfolded', () => {
  const key = laneKey(parseView(JSON.stringify([CLOSED])).lanes[0]!);
  for (const flipped of [new Set<string>(), new Set([key])]) {
    const rows = rowsOf([monitor('monitoring', '00:10'), CLOSED], 60, flipped);
    assert.equal(rows.filter((r) => r.kind === 'lane').length, 2);
    assert.equal(new Set(rows.map((r) => r.id)).size, rows.length, 'no two rows share an id');
    assert.equal(rows.find((r) => r.kind === 'lane')?.id, `L${key}`, 'the open lane keeps the plain id, which the cursor and the card name');
  }
});

for (const width of [28, 36, 60, 90]) {
  test(`refreshes and scrolling leave one line per monitor at width ${width}`, () => {
    const view = (check: string, others: number, section = 'monitoring'): Row[] =>
      rowsOf([monitor(section, check), ...Array.from({length: others}, (_, i) => lane(`work-${i}`, 'working')), CLOSED], width);
    const draw = (rows: readonly Row[], scroll = 0) => <ListView rows={rows} scroll={scroll} height={20} cursor={-1} width={width} />;
    const app = render(draw(view('00:10', 1)));
    for (let i = 1; i <= 6; i++) {
      app.rerender(draw(view(`00:1${i}`, i % 3)));
      app.rerender(draw(view(`00:1${i}`, i % 3, i % 2 ? 'needs' : 'monitoring'), i % 3));
    }
    const rows = view('00:19', 1);
    app.rerender(draw(rows));
    const lines = (app.lastFrame() ?? '').split('\n');
    const at = lines.findIndex((l) => l.startsWith('MONITORING (1)'));
    assert.equal(at, 0, `nothing above the first header:\n${lines.join('\n')}`);
    assert.equal(count(app.lastFrame(), '[stop] x'), 1, `one monitor line:\n${lines.join('\n')}`);
    assert.match(lines[2] ?? '', /◉ mo.*\[stop\] x$/, 'the monitor is one line, under its column titles');
    assert.match(lines[4] ?? '', /^WORKING \(1\)/, 'no second line of the monitor pushes the next section down');
    assert.equal(lines.filter((l) => l.trim() !== '').length, rows.filter((r) => r.kind !== 'gap').length, 'a line per row, no more');
    app.unmount();
  });
}
