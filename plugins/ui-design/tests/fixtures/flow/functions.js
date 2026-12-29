// every function that the page of template 4 had, in the page of now: visible, and it works
function contrastOf(b) { const cs = getComputedStyle(b), l = [cs.color, cs.backgroundColor].map(c => _lum(parseColor(c))).sort((x, y) => y - x); return (l[0] + .05) / (l[1] + .05); }
run(async () => {
  await nap(1500);
  const root = document.documentElement, chip = id => q('#' + id), own = name => [...document.querySelectorAll('#own .chip')].find(c => c.querySelector('.lab').textContent === name), val = c => c.querySelector('.val').textContent;
  const inView = e => { const r = e.getBoundingClientRect(); return seen(e) && r.left >= 0 && r.right <= innerWidth + 1 && r.top >= 0 && r.bottom <= innerHeight; };
  const ALL = ['b-score', 'b-size', 'b-theme', 'b-vision', 'b-lang', 'b-fav', 'b-annot', 'b-help', 'c-approve', 'c-change', 'send'];
  ok('each function has a button in view, with no click', ALL.every(id => inView(chip(id))), ALL.filter(id => !inView(chip(id))));

  // score
  q('.tab[data-tab="A"]').click(); ok('the score of a good design shows', /^Score\s+✓$/.test(chip('b-score').innerText.replace('▾', '').trim()), chip('b-score').innerText);
  q('.tab[data-tab="B"]').click(); ok('and of one with a failure', val(chip('b-score')) === '1 failure', val(chip('b-score')));
  chip('b-score').click();
  ok('one click: the eight lines', ['Contrast (WCAG)', 'Semantics', 'Keyboard & focus', 'Layout & motion', 'Testability', 'i18n coverage', 'Design system', 'axe-core'].every(t => q('#pop-score').innerText.includes(t)) && (q('#pop-score').innerText.match(/✓ pass/g) || []).length === 7, q('#pop-score').innerText);
  ok('and what failed', /Hello.*contrast/.test(q('#pop-score li')?.innerText), q('#pop-score li')?.innerText);
  ok('the red report is there, to send failures', seen(q('#a11y-report')) && !!q('#a11y-send') && !!q('#a11y-body input[type="checkbox"]'));
  q('#a11y-body input[type="checkbox"]').click(); q('#a11y-send').click(); await nap(100);
  ok('ticked failures go to the agent, and the card stays open', /^### A11y fixes requested/.test(__posts[0]?.body.selection) && __posts[0].body.keep === true, JSON.stringify(__posts)); __posts.length = 0;

  // select all, in the red report
  const real = window.__a11yIssueObjects, rep = q('#a11y-report'), all = () => q('#a11y-all'), picks = () => [...document.querySelectorAll('.a11y-pick')], ticked = () => picks().map(c => +c.checked).join('');
  const groupAll = () => [...document.querySelectorAll('.a11y-group > button')], big = b => b.offsetWidth >= 24 && b.offsetHeight >= 24;
  const two = sev => [mk('A', 'contrast', 'p.one', 'first', { severity: sev }), mk('A', 'contrast', 'p.two', 'second', { severity: sev }), mk('B', 'contrast', 'p.three', 'third', { severity: sev })];
  for (const sev of ['error', 'warn']) {
    showIssues(two(sev).slice(0, 2));
    ok(sev + ': with one group, only the bar has a Select all', seen(all()) && all().textContent === 'Select all' && groupAll().length === 0);
    showIssues(two(sev)); q('#a11y-body details').open = false; q('#a11y-note').value = 'my note';
    all().focus(); all().click();
    ok(sev + ': Select all ticks each issue, also in a closed group', ticked() === '111' && all().textContent === 'Clear all' && document.activeElement === all(), ticked());
    ok(sev + ': it sends nothing and keeps the note', __posts.length === 0 && q('#a11y-note').value === 'my note');
    all().click(); ok(sev + ': Clear all unticks them', ticked() === '000' && all().textContent === 'Select all', ticked());
    picks().forEach(c => c.click()); ok(sev + ': the last tick by hand changes the text', all().textContent === 'Clear all' && groupAll().every(b => b.textContent === 'Clear all'));
    picks()[0].click(); ok(sev + ': and so does an untick', all().textContent === 'Select all' && groupAll().map(b => b.textContent).join() === 'Select all,Clear all');
    all().click(); all().click(); groupAll()[0].click();
    ok(sev + ': the button of a group ticks only its group', ticked() === '110' && all().textContent === 'Select all' && groupAll().map(b => b.getAttribute('aria-label')).join() === 'Clear all: Option A,Select all: Option B', ticked());
    q('#a11y-send').click(); await nap(100);
    ok(sev + ': the message has its present form', __posts.length === 1 && __posts[0].body.keep === true && __posts[0].body.selection === ['### A11y fixes requested — cart', ...two(sev).slice(0, 2).map(i => '- ' + issueText(i)), '- Notes: my note'].join('\n'), JSON.stringify(__posts)); __posts.length = 0;
    all().click(); showIssues(two(sev)); ok(sev + ': a bar that is made again shows the true state', ticked() === '000' && all().textContent === 'Select all');
    for (const t of ['light', 'dark']) { root.dataset.theme = t; ok(sev + ', ' + t + ': the buttons are large enough, with enough contrast', [all(), ...groupAll()].every(b => big(b) && contrastOf(b) >= 4.5), [all(), ...groupAll()].map(b => b.offsetWidth + 'x' + b.offsetHeight + ' ' + contrastOf(b)).join()); }
    root.dataset.theme = 'light';
  }
  rep.style.width = '390px'; rep.style.right = 'auto';
  ok('at 390 px the report does not break', q('#a11y-body').scrollWidth <= q('#a11y-body').clientWidth && [all(), q('#a11y-send'), ...groupAll()].every(b => b.getBoundingClientRect().right <= 390 && b.offsetHeight < 40), q('#a11y-body').scrollWidth);
  rep.style.width = rep.style.right = '';
  const again = await auditA11y(); ok('the audit does not report the new buttons', again.length === real.length && !again.some(i => /a11y-|Select all|Clear all/.test(issueText(i))), JSON.stringify(again));
  showIssues(real);

  // size, theme, colour vision, language, direction
  chip('b-size').click(); q('[data-size="1280x800"]').click();
  const pv = q('.option.active .preview'); ok('a size is the true size', pv.clientWidth === 1280 && pv.clientHeight === 800 && /Desktop 1280 x 800/.test(val(chip('b-size'))), pv.clientWidth + 'x' + pv.clientHeight);
  q('[data-size="844x390"]').click(); ok('a phone on its side too', pv.clientWidth === 844 && pv.clientHeight === 390 && /on its side/.test(val(chip('b-size'))));
  ok('sizes: fit, desktop, tablet, phone, its side', document.querySelectorAll('#size-toggle button').length === 5); q('[data-size=""]').click(); ok('and back to fit here', val(chip('b-size')) === 'Fit here' && !root.dataset.size);
  chip('b-theme').click(); for (const t of ['dark', 'light']) { q(`[data-theme-opt="${t}"]`).click(); ok('theme ' + t, root.dataset.theme === t && val(chip('b-theme')).toLowerCase() === t); }
  chip('b-vision').click(); ok('colour vision has the five names', ['Normal', 'Protan', 'Deutan', 'Tritan', 'Mono'].every(t => q('#vision-toggle').textContent.includes(t)));
  for (const v of ['protan', 'deutan', 'tritan', 'mono', '']) { q(`[data-vision="${v}"]`).click(); ok('colour vision ' + (v || 'normal'), (root.dataset.vision || '') === v && (v ? getComputedStyle(pv).filter.includes('cvd-' + v) : getComputedStyle(pv).filter === 'none')); }
  chip('b-lang').click(); q('[data-lang="pt"]').click(); ok('language', q('.option.active [data-i18n="hi"]').textContent === 'Olá' && /Portug/.test(val(chip('b-lang'))), val(chip('b-lang')));
  q('[data-lang="qps"]').click(); ok('long words', /~~/.test(q('[data-i18n="hi"]').textContent));
  q('[data-dir="rtl"]').click(); ok('right to left', root.dir === 'rtl' && /right to left/.test(val(chip('b-lang')))); q('[data-dir="ltr"]').click(); q('[data-lang="en"]').click();

  // the controls of the design, as an older page has them
  ok('the controls of the design are in the bar, with their values', val(own('Theme')) === 'Paper' && val(own('Desktop')) === 'Fit here' && val(own('Cards')) === '4' && !!own('The bell rings'), q('#own').innerText);
  own('Cards').click(); ok('a press shows only that group', seen(q('#pop-own [aria-label="Cards"]')) && !seen(q('#pop-own [aria-label="Theme"]')));
  [...document.querySelectorAll('#pop-own [aria-label="Cards"] button')].pop().click(); await nap(50);
  ok('its own code still works, and the bar follows', window.own.now.n === '60' && val(own('Cards')) === '60' && seen(q('#pop-own [aria-label="Cards"]')) && !seen(q('#pop-own [aria-label="Theme"]')), val(own('Cards')));
  own('The bell rings').click(); q('#pop-own [data-read]').click(); ok('an action works too', window.own.read === 1);

  // the keyboard
  chip('b-theme').focus(); document.activeElement.click(); document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));
  ok('Escape closes a choice and goes back to its button', !seen(q('#pop-theme')) && document.activeElement === chip('b-theme') && chip('b-theme').getAttribute('aria-expanded') === 'false');
  ok('each button of the bar can have the focus and has a name', [...document.querySelectorAll('#bar button')].filter(seen).every(b => (b.focus(), document.activeElement === b) && (b.getAttribute('aria-label') || b.textContent).trim()));

  // help, favorite, annotate, aspects, notes, review, copy
  chip('b-help').click(); ok('help: how to turn the mode off, and the way back to the agent', /ITERATIVE_UI_OFF/.test(q('#pop-help').innerText) && /Way back to the agent/.test(q('#pop-help').innerText)); chip('b-help').click();
  q('.tab[data-tab="B"]').click(); chip('b-fav').click(); ok('favorite in one click', chip('b-fav').getAttribute('aria-pressed') === 'true' && /★/.test(chip('b-fav').textContent));
  chip('b-annot').click(); ok('annotate in one click', root.classList.contains('pointing')); q('[data-testid="b-save"]').click(); q('#note-text').value = 'Greener'; q('#note-save').click();
  q('.option.active .aspects input').click(); q('#notes').value = 'Good so far'; q('#notes').dispatchEvent(new Event('input'));
  ok('the review shows the favorite, the likes and the notes', q('#closest input[value="B"]').checked && /You like: Loud: aspect/.test(q('#liked').textContent) && /Greener/.test(q('#notes-list').textContent), q('#liked').textContent);
  ok('copy is in view in the review', seen(q('#copy'))); q('#copy').click(); await nap(100);
  ok('copy gives the whole answer', ['- Favorite: Option B', '- Liked aspects:', '": Greener', '- Notes: Good so far'].every(t => q('#out').textContent.includes(t)), q('#out').textContent);
  chip('c-approve').click(); q('#send').click(); await nap(100); ok('use this one: approve and send', /- Use: Option B — Loud \(as-is, final\)/.test(__posts.find(p => /answer/.test(p.url))?.body.selection));
});
