// the page of an answered card; then the next round comes
run(async () => {
  ok('the hub box gives way to the page', !seen(q('#hub-answered')) && seen(q('#sent-list')));
  ok('it says what was sent, with no selector', /On the button “Save”/.test(q('#sent-list').textContent) && !/div\.box/.test(q('#sent-list').textContent), q('#sent-list').textContent);
  ok('it says what happens now', /works on the next round/.test(q('#next').textContent), q('#next').textContent);
  ok('nothing can be sent twice', !q('#send') && !q('#c-approve'));
  q('#sent-list .show').click(); ok('a note shows its element', q('[data-testid="b-save"]').hasAttribute('data-flash') && q('.option.active').dataset.option === 'B');
  __state.pending = [{ id: 'cart-r3' }, { id: 'cart-r2' }, { id: 'other-r9' }]; await nap(5000);
  ok('the page goes to the next round by itself', window.__went === '/decision/cart-r2', window.__went);
});
