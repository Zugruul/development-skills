// a narrow screen (the text is so large that the width is that of a phone), and a design with one size
run(async () => {
  document.documentElement.style.fontSize = '46px'; dispatchEvent(new Event('resize')); await nap(1500);
  ok('the page is the one for a phone', document.documentElement.classList.contains('tiny'));
  const wide = e => { const r = e.getBoundingClientRect(); return seen(e) && r.left >= -1 && r.right <= innerWidth + 1; };
  ok('each button is on the screen, with no sideways scroll', ['b-score', 'b-theme', 'b-vision', 'b-annot', 'b-help', 'c-approve', 'c-change', 'send'].every(id => wide(q('#' + id))) && document.documentElement.scrollWidth <= innerWidth + 1, document.documentElement.scrollWidth);
  q('#b-theme').click(); const pop = q('#pop-theme').getBoundingClientRect(), by = q('#b-theme').getBoundingClientRect();
  ok('a choice opens inside the screen, close to its button', wide(q('#pop-theme')) && pop.top >= by.bottom - 1 && pop.top < q('#bar').getBoundingClientRect().bottom + 60, pop.top + ' ' + by.bottom); q('[data-theme-opt="dark"]').click(); ok('and works', document.documentElement.dataset.theme === 'dark');
  ok('a design with one size has no size control, only the words', !seen(q('#b-size')) && /Size 300 x 80/.test(q('#size-now').textContent), q('#size-now').textContent);
  ok('one language: no language control; one design: no favorite; no controls of its own: no empty place', !q('#b-lang') && !seen(q('#own')) && !seen(q('#b-fav')));
});
