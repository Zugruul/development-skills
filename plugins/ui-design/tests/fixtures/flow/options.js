// two options: point, write, send; the design stays first
run(async () => {
  ok('one bar holds the name, the tabs and the answer', ['#name', '.tabbar', '#c-approve', '#c-change', '#send'].every(s => q('#bar').contains(q(s)) && seen(q(s))));
  ok('the design starts high on the screen, under the bar', q('.option.active').getBoundingClientRect().top < 130, q('.option.active').getBoundingClientRect().top);
  ok('the name shows without the words for the agent', q('#name').textContent === 'The cart', q('#name').textContent);
  ok('nothing is chosen, so Send says what is missing', (q('#send').click(), /First choose/.test(q('#status').textContent)), q('#status').textContent);
  ok('and sends nothing', __posts.length === 0);
  q('.tab[data-tab="B"]').click();
  ok('a tab says that it is selected', q('.tab[data-tab="B"]').getAttribute('aria-selected') === 'true');
  q('#c-change').click();
  ok('Ask for changes opens the list of notes', seen(q('#answer')) && seen(q('#point')));
  q('#send').click(); ok('an empty request is not sent', __posts.length === 0 && /what must change/.test(q('#status').textContent), q('#status').textContent);
  let pressed = 0; const save = q('[data-option="B"] [data-testid="b-save"]'); save.addEventListener('click', () => pressed++);
  q('#point').click(); save.click();
  ok('pointing at a button does not press it', pressed === 0 && seen(q('#note-pop')));
  ok('the note names the button in plain words', /the button “Save”/.test(q('#note-h').textContent), q('#note-h').textContent);
  q('#note-text').value = 'Make it\ngreen'; q('#note-save').click();
  ok('the note is in the list', /the button “Save”/.test(q('#notes-list').textContent) && !/button\./.test(q('#notes-list').textContent), q('#notes-list').textContent);
  ok('Send says how much it sends', q('#send').textContent === 'Send 1 note', q('#send').textContent);
  save.click(); ok('after the note the design works again', pressed === 1);
  // the keyboard way
  q('#point').click(); const key = k => document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key: k, bubbles: true, cancelable: true }));
  key('ArrowDown'); key('ArrowRight'); ok('the arrow keys choose a part', !!q('[data-point]')); key('Enter');
  ok('and Enter writes a note', seen(q('#note-pop')) && document.activeElement === q('#note-text')); q('#note-cancel').click();
  ok('a note that is cancelled is not kept', q('#notes-list').children.length === 1);
  q('#closest input[value="A"]').click();
  q('[data-option="A"] .aspects input').click();
  q('#notes').value = 'Less blue'; q('#notes').dispatchEvent(new Event('input'));
  ok('the notes are kept for a reload', /Less blue/.test(localStorage.getItem('ui-draft-cart-r1')));
  __down = 1; q('#send').click(); await nap(2500);
  ok('a hub that stopped is started again, and Send goes on', __posts.some(p => /1.api.restore/.test(p.url)));
  const sent = __posts.find(p => /answer/.test(p.url))?.body.selection;
  const want = '### UI selection — cart\n- Favorite: Option A — Quiet\n- Liked aspects:\n  - Option A (Quiet): aspect\n- Element notes:\n  - Option B [div.box > button.b-save] "Save": Make it green\n- Notes: Less blue';
  ok('the answer text is the one that agents read', sent === want, sent);
  await nap(900); ok('the page loads again to show the answer', __reloads === 1);
  ok('and the draft is gone', localStorage.getItem('ui-draft-cart-r1') === null);
});
