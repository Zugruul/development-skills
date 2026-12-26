// a page of an older template after ui-options.sh upgrade
run(async () => {
  ok('an upgraded page has the new bar', seen(q('#c-approve')) && seen(q('#send')));
  ok('and none of the old rows', !seen(q('.option .head')) && !seen(q('body > .hint')) && !seen(q('.tab[data-tab="review"]')));
  q('#c-approve').click(); q('#send').click(); await nap(100);
  ok('and it sends', /^### UI selection — legacy-demo\n- Use: Option /.test(__posts.find(p => /answer/.test(p.url))?.body.selection), q('#status').textContent + ' ' + JSON.stringify(__posts));
});
