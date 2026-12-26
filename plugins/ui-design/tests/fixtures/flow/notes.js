// a note belongs to the design: a change of state, tab, theme, language or size never loses it
run(async () => {
  const all = ['Seeds', 'Pots', 'Gloves'], row = i => mock.box.querySelectorAll('.row')[i], li = i => q('#notes-list').children[i], marked = () => [...document.querySelectorAll('.preview [data-note]')];
  const write = async (el, text) => { if (!seen(q('#answer'))) q('#c-change').click(); q('#point').click(); el.click(); q('#note-text').value = text; q('#note-save').click(); await nap(80); };
  const text = () => { q('#copy').click(); return q('#out').textContent; };

  // drawn again, as new elements
  await write(row(1).querySelector('.less'), 'bigger');
  mock.draw(all); await nap(150);
  ok('drawn again: the mark is on the same row', marked().length === 1 && row(1).contains(marked()[0]), marked().map(e => e.parentElement.textContent));
  mock.draw(['Gloves', 'Pots']); await nap(150);
  ok('the rows in another order: the mark goes with its row', marked().length === 1 && marked()[0].parentElement.textContent.includes('Pots'));
  mock.draw(['Seeds', 'Gloves']); await nap(150);
  ok('its row is gone: no mark on another row', marked().length === 0, marked().map(e => e.parentElement.textContent));
  ok('the note stays in the list, and says why', q('#notes-list').children.length === 1 && /bigger/.test(li(0).textContent) && /not shown in this state/i.test(li(0).innerText), li(0).innerText);
  mock.draw(all); await nap(150);
  ok('the row is back: the mark too', marked().length === 1 && row(1).contains(marked()[0]) && !/not shown/i.test(li(0).innerText));
  q('#point').click(); row(1).querySelector('.less').click();
  ok('the new element opens the same note', q('#note-text').value === 'bigger', q('#note-text').value); q('#note-cancel').click();

  // two equal elements, one goes away
  await write(mock.box.querySelectorAll('.tag')[1], 'other word');
  mock.draw(all, 2); await nap(150); ok('two equal parts: the mark is on the second', marked().includes(mock.box.querySelectorAll('.tag')[1]) && !marked().includes(mock.box.querySelectorAll('.tag')[0]));
  mock.draw(all, 1); await nap(150); ok('one of them goes away: no guess', !marked().some(e => e.matches('.tag')) && q('#notes-list').children.length === 2);
  mock.draw(all, 2); await nap(150); ok('both are back: the mark too', marked().includes(mock.box.querySelectorAll('.tag')[1]));

  // a test id is enough, also when the text changes
  await write(q('[data-testid="a-pay"]'), 'green');
  mock.draw(['Seeds']); await nap(150); ok('the test id finds a part with a new text', marked().includes(q('[data-testid="a-pay"]')));
  const count = q('[data-testid="a-count"]'); count.click(); await write(count, 'why'); count.click(); await nap(150); ok('a part that changes its own text keeps its mark', marked().includes(count));
  mock.draw(all); await nap(150);

  // hidden and shown by a switch of the page; a note that is open at that moment
  q('#point').click(); q('.extra p').click(); q('#note-text').value = 'half wri'; q('#note-text').dispatchEvent(new Event('input', { bubbles: true }));
  q('[data-switch="delivery"] [data-value="off"]').click(); mock.draw([], 0); await nap(150);
  ok('a note that is open stays open, with its text', seen(q('#note-pop')) && q('#note-text').value === 'half wri');
  ok('it is kept for a reload too', /half wri/.test(localStorage.getItem('ui-draft-cart-r1')));
  q('#note-text').value = 'half written'; q('#note-save').click(); await nap(80);
  ok('and it is saved on a part that is hidden now', /half written/.test(li(4)?.innerText) && /not shown/i.test(li(4)?.innerText), li(4)?.innerText);
  ok('nothing is lost in an empty state', q('#notes-list').children.length === 5 && [0, 1, 2, 4].every(i => /not shown/i.test(li(i).innerText)));

  // Send and copy: everything, with the state
  const sent = text();
  ok('the answer has each note, also of hidden parts', ['bigger', 'other word', 'green', 'why', 'half written'].every(w => sent.includes('": ' + w)), sent);
  ok('it says in which state the note was made', /": half written\n    - State: Delivery = on\b/.test(sent), sent);
  ok('and which one of equal parts it is', /": bigger\n(    - State: .*\n)?    - Element: in “Pots/.test(sent), sent);

  ok('and the number of one that has nothing else', /": other word\n(    - State: .*\n)?    - Element: number 2 of 2/.test(sent), sent);

  // a press on the note brings the state back, and opens it; with the keyboard
  li(4).querySelector('.show').focus(); document.activeElement.click(); await nap(700);
  ok('a press brings the state back', seen(q('.extra p')) && q('.extra p').hasAttribute('data-note'));
  ok('and opens the note', seen(q('#note-pop')) && q('#note-text').value === 'half written'); q('#note-cancel').click();
  q('[data-testid="a-empty"]').click(); await nap(150); ok('a tab in the design hides the rows', /not shown/i.test(li(0).innerText));
  li(0).querySelector('.show').click(); await nap(700);
  ok('a press goes back to the first tab of the design', q('[data-testid="a-list"]').getAttribute('aria-selected') === 'true' && row(1).contains(marked().find(e => e.matches('.less')))); q('#note-cancel').click();

  // tab, theme, language and size
  q('.tab[data-tab="B"]').click(); q('.tab[data-tab="A"]').click(); q('[data-theme-opt="dark"]').click(); q('[data-vision="mono"]').click(); q('[data-size="390x844"]').click(); mock.draw(all); await nap(300);
  ok('another tab, the dark theme, colours and size: all notes and marks are there', q('#notes-list').children.length === 5 && marked().length === 5, marked().length);
  ok('a mark shows in the dark theme', getComputedStyle(marked()[0]).outlineStyle === 'solid');

  // a reload: the notes come back from the draft; an author who copies old markup adds no mark
  const kept = JSON.parse(localStorage.getItem('ui-draft-cart-r1')); ok('the draft holds each note', kept.notes.length === 5);
  q('#c-change').click(); q('#c-change').click(); mock.draw(['Seeds']); await nap(120); Answer.notes = kept.notes; mock.draw(all); await nap(200);
  ok('notes from the draft find their parts again', marked().length === 5 && row(1).contains(marked().find(e => e.matches('.less'))), marked().map(e => e.outerHTML).join());
  // a note of the page before this one knew only the path, the text and the name
  Answer.notes.push({ option: 'A', path: 'div.shop > div.drawn > h3.sum', quote: 'Total', name: 'the title “Total”', note: 'old' }); mock.draw(all); await nap(150);
  ok('an older note finds its part', q('.sum').getAttribute('data-note') === 'old'); Answer.notes.pop();
  const copy = mock.box.innerHTML; mock.box.innerHTML = copy + copy.match(/<p class="tag".*?<\/p>/)[0].replace('<p', '<p data-note="x"'); await nap(150);
  ok('a mark that no note has is taken away', !document.querySelector('.preview [data-note="x"]'));

  // Send takes the note that is open
  q('#point').click(); q('.sum').click(); q('#note-text').value = 'last one'; q('#send').click(); await nap(200);
  ok('Send takes the open note with it', /": last one/.test(__posts.find(p => /answer/.test(p.url))?.body.selection), q('#status').textContent + JSON.stringify(__posts));
});
