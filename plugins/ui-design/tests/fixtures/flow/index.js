// the list: what waits is first, updates in place, remove and undo
const T = Date.now() / 1000, card = (id, state, extra) => ({ id, state, title: id.replace(/-r\d+$/, '') + ': is this ' + id + '?', repo: '/src/demo', design: id.replace(/-r\d+$/, ''), round: +(/-r(\d+)$/.exec(id) || [0, 1])[1], started: T - 7200, ...extra });
const said = t => ({ answer: { at: T - 3600, lines: [{ kind: 'text', text: t }] } });
window.__entries = [card('a-r1', 'answered', said('first')), card('a-r2', 'answered', said('You approved Quiet.')), card('b-r1', 'pending')];
run(async () => {
  await nap(3200);   // the page asks every 3 seconds; its first turn was before this list
  ok('what waits is a large card with one Open', document.querySelectorAll('#wait li').length === 1 && q('#wait a.open').getAttribute('href') === '/go/b-r1');
  ok('the question shows without the name for the agent', q('#wait h2').textContent === 'Is this b-r1?', q('#wait h2').textContent);
  ok('it says how long ago, with no seconds', /2 hours ago/.test(q('#wait').textContent));
  ok('the rounds of a design are one closed line', document.querySelectorAll('#done > li').length === 1 && !q('.group').open && /You approved Quiet\./.test(q('.group summary').textContent));
  ok('no word about a stopped page', !/down|live|hub/i.test(q('main').innerText));
  ok('no search for a short list', q('#q').hidden);
  const el = q('#wait li'), top = el.getBoundingClientRect().top; q('.group').open = true; q('#wait a.open').focus();
  __entries.push(card('c-r1', 'pending', { started: T })); await nap(3200);
  ok('a new card comes last and moves nothing', q('#wait li') === el && el.getBoundingClientRect().top === top && document.querySelectorAll('#wait li').length === 2);
  ok('the focus and the open line stay', document.activeElement === q('#wait a.open') && q('.group').open);
  ok('a screen reader hears it', /1 new design waits/.test(q('#say').textContent), q('#say').textContent);
  const remove = () => q('#wait [data-act="remove"]').click();
  remove(); ok('Remove hides the card and offers Undo', document.querySelectorAll('#wait li').length === 1 && seen(q('#undo')) && !__posts.length);
  q('#undo').click(); ok('Undo brings it back', document.querySelectorAll('#wait li').length === 2 && !__posts.length);
  remove(); dispatchEvent(new Event('pagehide')); ok('it is removed when the page closes', __posts.length === 1 && /unregister/.test(__posts[0].url) && __posts[0].body.id === 'b-r1');
  __entries = Array.from({ length: 12 }, (_, i) => card('d' + i + '-r1', 'answered', said('x' + i))); await nap(3200);
  ok('a long list is short at first, with a search', document.querySelectorAll('#done > li').length === 6 && !q('#q').hidden && /Nothing waits/.test(q('#none').textContent));
  q('#q').value = 'd11'; q('#q').dispatchEvent(new Event('input')); ok('the search finds one', document.querySelectorAll('#done > li').length === 1);
});
