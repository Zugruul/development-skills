// one design in two views, with switches; approve
run(async () => {
  const wide = q('.option.active [data-canvas]').getBoundingClientRect(), room = q('.option.active .preview').getBoundingClientRect();
  ok('the left side of a wide design is in reach', wide.width > room.width && wide.left >= room.left, wide.left + ' ' + room.left);
  ok('the controls of the design have one place, and the bar says their value', q('#pop-own').contains(q('[data-switch="cards"]')) && !seen(q('[data-switch="cards"]')) && /^Cards\s+4$/.test(q('#own .chip').textContent.trim()) && seen(q('#own .chip')), q('#own').textContent);
  q('#own .chip').click(); let ev = null; document.addEventListener('design-switch', e => { ev = e.detail; });
  q('[data-switch="cards"] [data-value="0"]').click();
  ok('a switch changes the design', q('.option.active .preview').dataset.swCards === '0' && ev.value === '0');
  ok('the views keep their order', [...document.querySelectorAll('.tab')].slice(0, 2).map(t => t.dataset.tab).join() === 'A,B');
  ok('the bar says the size, the theme and the colour vision, with no click', /Fit here|1280|2000/.test(q('#bar-tools').innerText) && /Theme\s+(Light|Dark)/.test(q('#b-theme').innerText) && /Normal/.test(q('#b-vision').innerText), q('#bar-tools').innerText);
  q('#b-theme').click(); ok('one click opens a choice, and closes the one before', seen(q('#theme-toggle')) && !seen(q('#pop-own')));
  q('[data-theme-opt="dark"]').click(); q('[data-vision="mono"]').click(); q('[data-size="390x844"]').click();
  ok('the page remembers the view', /"theme":"dark"/.test(localStorage.getItem('ui-design-view')) && /"vision":"mono"/.test(localStorage.getItem('ui-design-view')) && /"size":"390x844"/.test(localStorage.getItem('ui-design-view')), localStorage.getItem('ui-design-view'));
  document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); ok('Escape closes the menu', !seen(q('#pop-theme')) && document.activeElement === q('#b-theme'));
  ok('the text about the mode is only in Help', !seen(q('#pop-help')) && /ITERATIVE_UI_OFF/.test(q('#pop-help').textContent));
  q('#c-approve').click(); ok('an approval is for all views', /Quiet and Loud/.test(q('#answer-lead').textContent), q('#answer-lead').textContent);
  q('#send').click(); await nap(100);
  const sent = __posts.find(p => /answer/.test(p.url))?.body;
  ok('the approval keeps its line, and adds the views', sent.selection === '### UI selection — cart\n- Use: Option A — Quiet (as-is, final)\n- Applies to: Quiet, Loud' && sent.keep === false, sent.selection);
});
