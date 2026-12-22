// rdap-ps website: theme button (automatic, light, dark; for this visit only, nothing is stored) and the
// install command's Copy button.
(function () {
  'use strict';
  var root = document.documentElement,
    button = document.querySelector('.theme'),
    modes = ['automatic', 'light', 'dark'],
    mode = 0;
  if (button) {
    button.addEventListener('click', function () {
      mode = (mode + 1) % modes.length;
      if (mode) root.setAttribute('data-theme', modes[mode]);
      else root.removeAttribute('data-theme');
      button.setAttribute('aria-label', 'Theme: ' + modes[mode]);
      button.title = 'Theme: ' + modes[mode];
    });
  }

  document.querySelectorAll('[data-copy]').forEach(function (b) {
    b.addEventListener('click', function () {
      var text = document.getElementById(b.getAttribute('data-copy')).textContent,
        status = b.parentNode.querySelector('.copied');
      function done(msg) {
        if (status) status.textContent = msg;
      }
      if (navigator.clipboard) {
        navigator.clipboard.writeText(text).then(
          function () {
            done('Copied');
          },
          function () {
            done('Select the command to copy it');
          },
        );
      } else {
        done('Select the command to copy it');
      }
    });
  });
})();
