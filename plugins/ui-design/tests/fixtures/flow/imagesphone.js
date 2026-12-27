// a note with images on a phone (the text is so large that the width is that of a phone)
run(async () => {
  const tick = () => new Promise(r => { const c = new MessageChannel(); c.port1.onmessage = r; c.port2.postMessage(0); });
  const until = async is => { for (let i = 0; i < 1500; i++) { if (await is()) return true; for (let k = 0, x = 0; k < 2e7; k++) x += k % 7; await tick(); } return false; };
  document.documentElement.style.fontSize = '46px'; dispatchEvent(new Event('resize')); await nap(1500);
  ok('the page is the one for a phone', document.documentElement.classList.contains('tiny'));
  const c = document.createElement('canvas'); c.width = 300; c.height = 600; c.getContext('2d').fillRect(0, 0, 200, 300);
  const f = new File([Uint8Array.from(atob(c.toDataURL().split(',')[1]), x => x.charCodeAt(0))], 'phone.png', { type: 'image/png' }), d = new DataTransfer(); for (let i = 0; i < 6; i++) d.items.add(f);
  q('#c-change').click(); q('#point').click(); q('[data-testid="a-save"]').click();
  q('#note-file').files = d.files; q('#note-file').dispatchEvent(new Event('change', { bubbles: true })); await until(() => document.querySelectorAll('#note-images img').length === 6); await nap(100);
  const r = q('#note-pop').getBoundingClientRect(), pop = q('#note-pop');
  ok('the note with its images is on the screen', r.left >= 0 && r.right <= innerWidth + 1 && r.top >= 0 && r.bottom <= innerHeight + 1, JSON.stringify(r) + innerHeight);
  ok('nothing goes out at its side', pop.scrollWidth <= pop.clientWidth + 1 && document.documentElement.scrollWidth <= innerWidth + 1, pop.scrollWidth + ' ' + pop.clientWidth);
  q('#note-save').scrollIntoView({ block: 'nearest' }); const s = q('#note-save').getBoundingClientRect();
  ok('Save can be reached', s.top >= r.top && s.bottom <= r.bottom + 1, JSON.stringify(s));
  q('#note-images .look').click(); const b = q('#big').getBoundingClientRect(), i = q('#big img').getBoundingClientRect(), x = q('#big button').getBoundingClientRect();
  ok('the large view fits the screen, with its button', b.right <= innerWidth + 1 && b.left >= 0 && i.right <= innerWidth + 1 && x.top >= 0 && x.bottom <= innerHeight, JSON.stringify([b, i, x])); q('#big button').click();
});
