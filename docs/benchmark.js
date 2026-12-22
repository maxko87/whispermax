// Written by bench/tools/publish.py. Runs the race, shows a bar's details, opens the section a link points to.
(function () {
  var stage = document.querySelector('.md-stage');
  function run() {
    stage.classList.remove('md-run');
    void stage.offsetWidth; // restarts the animations
    stage.classList.add('md-run');
  }
  if (stage) {
    var button = stage.querySelector('.md-drop');
    if (button) { button.hidden = false; button.addEventListener('click', run); }
    var race = stage.querySelector('.md-race');
    if ('IntersectionObserver' in window) {
      var seen = new IntersectionObserver(function (entries) {
        if (entries[0].isIntersecting) { seen.disconnect(); run(); }
      }, { threshold: 0.35 });
      seen.observe(race);
    }
  }
  var target = location.hash && document.getElementById(location.hash.slice(1));
  if (target && target.tagName === 'DETAILS') { target.open = true; target.scrollIntoView(); }
  document.querySelectorAll('a[href^="#"]').forEach(function (link) {
    link.addEventListener('click', function () {
      var section = document.getElementById(link.getAttribute('href').slice(1));
      if (section && section.tagName === 'DETAILS') section.open = true;
    });
  });
  var rows = document.querySelectorAll('.md-row');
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
