// one design in two views, with switches; approve
run(async () => {
  const wide = q('.option.active [data-canvas]').getBoundingClientRect(), room = q('.option.active .preview').getBoundingClientRect();
  ok('the left side of a wide design is in reach', wide.width > room.width && wide.left >= room.left, wide.left + ' ' + room.left);
  ok('the switches of the design have one place, closed at first', q('#try').contains(q('[data-switch="cards"]')) && !seen(q('[data-switch="cards"]')) && seen(q('#b-try')));
  q('#b-try').click(); let ev = null; document.addEventListener('design-switch', e => { ev = e.detail; });
  q('[data-switch="cards"] [data-value="0"]').click();
  ok('a switch changes the design', q('.option.active .preview').dataset.swCards === '0' && ev.value === '0');
  ok('the views keep their order', [...document.querySelectorAll('.tab')].slice(0, 2).map(t => t.dataset.tab).join() === 'A,B');
  q('#b-view').click();
  ok('View holds theme, colours and width', ['#theme-toggle', '#vision-toggle', '#size-toggle'].every(s => seen(q(s))));
  q('[data-theme-opt="dark"]').click(); q('[data-vision="mono"]').click(); q('[data-size="390"]').click();
  ok('the page remembers the view', /"theme":"dark"/.test(localStorage.getItem('ui-design-view')) && /"vision":"mono"/.test(localStorage.getItem('ui-design-view')) && /"size":"390"/.test(localStorage.getItem('ui-design-view')), localStorage.getItem('ui-design-view'));
  document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); ok('Escape closes the menu', !seen(q('#pop-view')));
  ok('the text about the mode is only in Help', !seen(q('#pop-help')) && /ITERATIVE_UI_OFF/.test(q('#pop-help').textContent));
  q('#c-approve').click(); ok('an approval is for all views', /Quiet and Loud/.test(q('#answer-lead').textContent), q('#answer-lead').textContent);
  q('#send').click(); await nap(100);
  const sent = __posts.find(p => /answer/.test(p.url))?.body;
  ok('the approval keeps its line, and adds the views', sent.selection === '### UI selection — cart\n- Use: Option A — Quiet (as-is, final)\n- Applies to: Quiet, Loud' && sent.keep === false, sent.selection);
});
