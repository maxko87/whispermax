// Written by bench/tools/publish.py. Shows the details of a bar when it is pointed at or focused.
(function () {
  var rows = document.querySelectorAll('.bm-row');
  if (!rows.length) return;
  var tip = document.createElement('div');
  tip.className = 'bm-tip';
  tip.hidden = true;
  document.body.appendChild(tip);
  function show(row, x, y) {
    tip.textContent = '';
    var value = document.createElement('b');
    value.textContent = row.getAttribute('data-value');
    tip.appendChild(value);
    tip.appendChild(document.createTextNode(row.getAttribute('data-tip')));
    tip.hidden = false;
    var box = tip.getBoundingClientRect();
    tip.style.left = Math.max(8, Math.min(x + 14, window.innerWidth - box.width - 8)) + 'px';
    tip.style.top = Math.max(8, Math.min(y + 16, window.innerHeight - box.height - 8)) + 'px';
  }
  rows.forEach(function (row) {
    row.addEventListener('pointermove', function (event) { show(row, event.clientX, event.clientY); });
    row.addEventListener('pointerleave', function () { tip.hidden = true; });
    row.addEventListener('focus', function () {
      var box = row.getBoundingClientRect();
      show(row, box.left + 110, box.top + 10);
    });
    row.addEventListener('blur', function () { tip.hidden = true; });
  });
})();
