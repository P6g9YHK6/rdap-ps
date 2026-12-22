// The page is built with the newest release of the time. When a newer one is out, say so here without waiting for
// the site to be built again. Offline or rate-limited: the built page stays as it is.
fetch('https://api.github.com/repos/P6g9YHK6/rdap-ps/releases/latest')
  .then(function (r) {
    return r.ok ? r.json() : Promise.reject();
  })
  .then(function (release) {
    var version = String(release.tag_name || '').replace(/^v/, ''),
      shown = document.querySelector('.version');
    if (!version || !shown || shown.textContent === version) return;
    document.querySelectorAll('.version').forEach(function (e) {
      e.textContent = version;
    });
    var date = document.querySelector('.date');
    if (date && release.published_at)
      date.textContent = 'Released ' + release.published_at.slice(0, 10) + ". What's new:";
    // the notes list the changes as "- " lines (ReleaseNotes in RDAP.psd1)
    // wrapped bullets continue on indented lines
    var lines = String(release.body || '')
        .replace(/\n {2,}/g, ' ')
        .split('\n')
        .filter(function (l) {
          return /^- /.test(l);
        })
        .map(function (l) {
          return l.slice(2).trim();
        }),
      list = document.getElementById('changes');
    if (!list || !lines.length) return;
    list.textContent = '';
    lines.forEach(function (text) {
      var li = document.createElement('li');
      li.textContent = text.replace(/`/g, '');
      list.appendChild(li);
    });
  })
  .catch(function () {});
