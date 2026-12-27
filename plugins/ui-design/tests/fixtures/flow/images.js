// the images of a note: paste, attach, drop, look, remove, add later, keep, refuse, copy and send
run(async () => {
  // Chrome's virtual time stands still while tasks run: work with files and the browser's store
  // takes real time, so this waits with work, not with a timer. Few long turns: many short ones make the
  // virtual time run on
  const tick = () => new Promise(r => { const c = new MessageChannel(); c.port1.onmessage = r; c.port2.postMessage(0); });
  const until = async (is, turns = 300) => { for (let i = 0; i < turns; i++) { if (await is()) return true; for (let k = 0, x = 0; k < 2e7; k++) x += k % 7; await tick(); } return false; };
  const draw = (w, h, type = 'image/png') => { const c = document.createElement('canvas'); c.width = w; c.height = h; const g = c.getContext('2d'); g.fillStyle = '#c33'; g.fillRect(0, 0, w, h); g.fillStyle = '#fff'; g.fillRect(4, 4, w / 2, h / 2);
    const [, d] = c.toDataURL(type).split(','), b = Uint8Array.from(atob(d), x => x.charCodeAt(0)); return b; };
  const file = (name, bytes, type = 'image/png') => new File([bytes], name, { type });
  const bag = (files, text) => { const d = new DataTransfer(); for (const f of files) d.items.add(f); if (text) d.setData('text/plain', text); return d; };
  const paste = (files, text) => { const e = new ClipboardEvent('paste', { clipboardData: bag(files, text), bubbles: true, cancelable: true }); q('#note-text').dispatchEvent(e); return e; };
  const attach = files => { q('#note-file').files = bag(files).files; q('#note-file').dispatchEvent(new Event('change', { bubbles: true })); };
  const thumbs = () => document.querySelectorAll('#note-images img').length, said = () => q('#note-said').textContent, li = i => q('#notes-list').children[i];
  const open = el => { if (!seen(q('#answer'))) q('#c-change').click(); q('#point').click(); el.click(); };
  const png = file('one.png', draw(40, 30)), A = q('[data-testid="a-save"]'), B = q('.option[data-option="A"] .box p');
  __state.images = { one: 5242880, all: 20971520, count: 20 };

  // paste
  open(A); q('#note-text').value = 'like this';
  ok('a note without images shows none, and says how to add one', thumbs() === 0 && seen(q('#note-attach')) && /paste or drop/i.test(q('#note-pop').innerText), q('#note-pop').innerText);
  ok('pasted text is not touched', !paste([], 'some words').defaultPrevented && thumbs() === 0);
  ok('text that comes with a picture of itself stays text', !paste([png], 'a cell').defaultPrevented);
  ok('a pasted image is taken', paste([png]).defaultPrevented); await until(() => thumbs() === 1);
  ok('and shows in the note', thumbs() === 1 && q('#note-text').value === 'like this', said());
  ok('and is announced', q('#note-said').getAttribute('role') === 'status' && /1 image/.test(said()), said());
  ok('a copied file is an image, although its name comes as text', paste([file('two.png', draw(20, 20))], 'two.png').defaultPrevented); await until(() => thumbs() === 2);
  ok('the second one', thumbs() === 2, said());

  // attach and drop
  ok('the button is for images only, several at once', q('#note-file').multiple && q('#note-file').accept === 'image/png,image/jpeg,image/webp,image/gif', q('#note-file').accept);
  attach([file('p.jpg', draw(30, 30, 'image/jpeg'), 'image/jpeg'), file('w.webp', draw(30, 30, 'image/webp'), 'image/webp')]); await until(() => thumbs() === 4);
  ok('two files at once', thumbs() === 4, said());
  const over = new DragEvent('dragover', { dataTransfer: bag([png]), bubbles: true, cancelable: true }); q('#note-pop').dispatchEvent(over);
  const drop = new DragEvent('drop', { dataTransfer: bag([file('d.png', draw(22, 22))]), bubbles: true, cancelable: true }); q('#note-text').dispatchEvent(drop); await until(() => thumbs() === 5);
  ok('a dropped file', over.defaultPrevented && drop.defaultPrevented && thumbs() === 5, said());
  const beside = new DragEvent('drop', { dataTransfer: bag([png]), bubbles: true, cancelable: true }); document.body.dispatchEvent(beside); await tick();
  ok('a file dropped beside the note does not replace the page', beside.defaultPrevented && thumbs() === 5);

  // what is refused, in words, and the text stays
  const no = async (name, f, words) => { q('#note-said').textContent = ''; const n = thumbs(); attach([f]); await until(() => said() !== ''); ok(name, thumbs() === n && words.test(said()) && q('#note-text').value === 'like this', said()); };
  await no('an SVG is refused', file('x.svg', '<svg xmlns="http://www.w3.org/2000/svg"/>', 'image/svg+xml'), /x\.svg.*PNG, JPEG, WebP or GIF/);
  await no('a page with the name and the type of an image too', file('x.png', '<!doctype html><b>x'), /x\.png.*PNG, JPEG, WebP or GIF/);
  await no('an image that is broken', file('broken.png', new Uint8Array([0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10, 1, 2, 3])), /broken\.png.*cannot be read/);
  await no('a file that is too large', file('huge.png', new Uint8Array(51 * 1048576)), /huge\.png.*too large/);
  LIMIT.count = 5; await no('too many', png, /5 images/); LIMIT.count = 20;
  const all = LIMIT.all; LIMIT.all = 10; await no('too many MB', png, /too large together/); LIMIT.all = all;

  // a very large one is made smaller
  attach([file('wide.png', draw(5000, 50))]); await until(() => thumbs() === 6 && q('#note-images li:last-child img').naturalWidth);
  ok('a very large image is made smaller', q('#note-images li:last-child img').naturalWidth === 2560, q('#note-images li:last-child img').naturalWidth);

  // look and remove, with the keyboard
  const look = q('#note-images li:last-child .look'), del = q('#note-images li:last-child .del');
  ok('each control has a name', /image 6/i.test(look.getAttribute('aria-label')) && /image 6/i.test(del.getAttribute('aria-label')), look.outerHTML);
  look.focus(); look.click(); ok('an image opens large', q('#big').open && q('#big img').src === look.querySelector('img').src && /image 6/i.test(q('#big img').alt), q('#big img').alt);
  q('#big button').click(); ok('and closes, back to its place', !q('#big').open && document.activeElement === look, document.activeElement.outerHTML);
  for (const n of [5, 4, 3, 2]) q('#note-images li:last-child .del').click();
  ok('remove takes it away, and the focus stays in the note', thumbs() === 2 && q('#note-pop').contains(document.activeElement), thumbs() + document.activeElement.outerHTML);
  ok('and it is announced', /removed/i.test(said()) && /2 images/.test(said()), said());

  // both themes: the rules engine, the contrast and the size of each control
  for (const t of ['light', 'dark']) {
    q(`[data-theme-opt="${t}"]`).click();
    const r = (await axe.run(q('#note-pop'))).violations.map(v => v.id + ' ' + v.nodes.map(n => n.html).join(' '));
    ok(`${t}: the note passes the audit`, !r.length, r);
    const small = [...q('#note-pop').querySelectorAll('button')].filter(b => seen(b) && (b.offsetWidth < 24 || b.offsetHeight < 24));
    ok(`${t}: each control is 24 px or larger`, !small.length, small.map(b => b.outerHTML));
    const low = [...q('#note-pop').querySelectorAll('button, p, label')].filter(e => seen(e) && e.textContent.trim() && _ratio(parseColor(getComputedStyle(e).color), _effBg(e)) < 4.5);
    ok(`${t}: each text has contrast`, !low.length, low.map(b => b.outerHTML));
  }

  // saved: the count is in the list, and it opens again
  q('#note-save').click(); await nap(80);
  ok('the list says how many images the note has', /like this/.test(li(0).innerText) && /2 images/.test(li(0).innerText), li(0).innerText);
  open(A); ok('the design opens the note again, with its images', thumbs() === 2 && q('#note-text').value === 'like this'); q('#note-images .del').click(); q('#note-cancel').click(); await nap(80);
  ok('Cancel keeps the images as they were', /2 images/.test(li(0).innerText), li(0).innerText);
  open(B); q('#note-text').value = 'bold'; q('#note-save').click(); await nap(80);
  ok('a note without images has no count', !/image/.test(li(1).innerText), li(1).innerText);
  li(1).querySelectorAll('button')[1].click(); paste([file('later.png', draw(24, 24))]); await until(() => thumbs() === 1); q('#note-save').click(); await nap(80);
  ok('an image can be added later, from the list', /1 image\b/.test(li(1).innerText), li(1).innerText);

  // a reload: the page forgets all, and reads its draft again
  const forget = async () => { Answer.notes = []; _editing = null; _open = []; Images.clear(); q('#note-pop').hidden = true; readDraft(); writeOn(); let done = false; _busy.then(() => { done = true; }); await until(() => done); showTab('A'); };
  open(B); q('#note-text').value = 'bold, and more'; q('#note-text').dispatchEvent(new Event('input', { bubbles: true })); paste([file('open.png', draw(26, 26))]); await until(() => thumbs() === 2);
  let stored = 0; await until(async () => { stored = await ImageStore.count(); return stored === 4; });
  ok('each image is in the store of the browser', stored === 4, stored);
  await forget();
  ok('a reload keeps the images of the notes', /2 images/.test(li(0).innerText), li(0).innerText);
  ok('and the note that was open, with its text and its images', seen(q('#note-pop')) && thumbs() === 2 && q('#note-text').value === 'bold, and more', thumbs() + q('#note-text').value);
  ok('the text store holds no image data', !/base64/.test(localStorage.getItem(DRAFT)) && localStorage.getItem(DRAFT).length < 6000, localStorage.getItem(DRAFT).length);
  q('#note-save').click(); await nap(80);
  q('.tab[data-tab="B"]').click(); q('.tab[data-tab="A"]').click(); q('[data-theme-opt="light"]').click(); await nap(80);
  ok('another tab and another theme keep them', /2 images/.test(li(0).innerText) && /2 images/.test(li(1).innerText), q('#notes-list').innerText);

  // the store is full: it says so, and nothing is lost on the page
  const put = ImageStore.put; ImageStore.put = async () => { throw new DOMException('full', 'QuotaExceededError'); };
  open(A); q('#note-text').value = 'like this one'; paste([file('full.png', draw(28, 28))]); await until(() => /storage/i.test(said()));
  ok('a full store is said in words', /storage of the browser is full/i.test(said()) && thumbs() === 3 && q('#note-text').value === 'like this one', said());
  q('#note-save').click(); await nap(80); ImageStore.put = put;
  ok('the note is saved, text and images', /like this one/.test(li(0).innerText) && /3 images/.test(li(0).innerText), li(0).innerText);
  await forget();
  ok('after a reload the text is there, and the lost image is named', /like this one/.test(li(0).innerText) && /2 images/.test(li(0).innerText) && /1 image/.test(q('#status').textContent), li(0).innerText + q('#status').textContent);

  // an image alone is a note
  const C = q('.option[data-option="A"] .box'); open(C); q('#note-text').value = ''; paste([file('alone.gif', Uint8Array.from(atob('R0lGODlhAQABAIAAAP///wAAACH5BAAAAAAALAAAAAABAAEAAAICRAEAOw=='), c => c.charCodeAt(0)), 'image/gif')]); await until(() => thumbs() === 1); q('#note-save').click(); await nap(80);
  ok('an image without words is a note', q('#notes-list').children.length === 3 && /1 image\b/.test(li(2).innerText), q('#notes-list').innerText);

  // copy: text only, and it says so
  q('#copy').click(); await until(() => /copied|selected/.test(q('#status').textContent));
  ok('the copied text says that the images are not in it', (q('#out').textContent.match(/    - Images: \d, not in this text/g) || []).length === 3, q('#out').textContent);
  ok('and the page says it too', /without/.test(q('#status').textContent) && /5 images/.test(q('#status').textContent), q('#status').textContent);

  // an older hub knows no images: nothing is sent, nothing is lost
  delete __state.images; q('#send').click(); let told = await until(() => /older/.test(q('#status').textContent));
  ok('an older hub: the page says it and sends nothing', told && !__posts.some(p => /answer/.test(p.url)) && q('#notes-list').children.length === 3, q('#status').textContent);
  // the hub refuses: its words show, the notes stay
  __state.images = { one: 5242880, all: 20971520, count: 20 }; window.__refuse = 'Image 1 is too large: the limit is 5 MB.';
  q('#send').click(); told = await until(() => /too large/.test(q('#status').textContent));
  ok('a refusal of the hub shows in words, and the notes stay', told && q('#notes-list').children.length === 3 && !!localStorage.getItem(DRAFT), q('#status').textContent);
  window.__refuse = '';

  // send: each image goes with the number of its note
  q('#send').click(); await until(() => __posts.some(p => /answer/.test(p.url)));
  const body = __posts.find(p => /answer/.test(p.url)).body;
  ok('Send delivers each image with its note', JSON.stringify(body.images.map(i => i.note)) === '[1,1,2,2,3]' && body.images.every(i => i.data.length > 20 && !/[^A-Za-z0-9+\/=]/.test(i.data)), JSON.stringify(body.images.map(i => [i.note, i.data.length])));
  ok('the text names no image: the hub does', !/Image/.test(body.selection) && /": See the image\.$/m.test(body.selection), body.selection);
  stored = 1; await until(async () => { stored = await ImageStore.count(); return stored === 0; });
  ok('a sent answer leaves no image in the browser', stored === 0, stored);
  const p = document.createElement('pre'); p.id = 'flow-post'; p.textContent = '##' + btoa(unescape(encodeURIComponent(JSON.stringify(body)))) + '##'; document.body.append(p);
});
