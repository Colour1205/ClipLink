// ClipLink site: small enhancements. The page works without them.
// (The language choice is made by a tiny inline script in each page's <head>.)
(function () {
  'use strict';

  var REPO = 'Colour1205/ClipLink';

  // ---- 1. The visitor's own platform: a filled button and an accent rule (the rows keep
  // their order, so the focus order matches what you see), and its screenshot.
  // A #dl-<platform> link wins the highlight (CSS :target). ----
  var ua = navigator.userAgent || '';
  var mine = /HarmonyOS|OpenHarmony/i.test(ua) ? 'harmonyos'
    : /Android/i.test(ua) ? 'android'
    : /iPhone|iPad|iPod/i.test(ua) ? 'ios'
    : /Windows/i.test(ua) ? 'windows' : '';
  var hashed = /^#dl-[a-z]+$/.test(location.hash) && document.getElementById(location.hash.slice(1));
  if (mine && !hashed) {
    var row = document.querySelector('[data-platform="' + mine + '"]');
    if (row) row.classList.add('is-yours');
  }

  // The screenshot is Windows on wide screens and Android on narrow ones (a <picture>).
  // A phone or tablet gets its own platform's at every width ("src width height alt").
  var shot = document.querySelector('.shot img');
  var spec = shot && mine && mine !== 'windows' && shot.getAttribute('data-' + mine);
  if (spec) {
    var parts = spec.split(' ');
    var source = shot.parentNode.querySelector('source');
    if (source) {
      source.srcset = parts[0];
      source.width = +parts[1];
      source.height = +parts[2];
    }
    shot.width = +parts[1];
    shot.height = +parts[2];
    shot.alt = parts.slice(3).join(' ');
    shot.src = parts[0];
    shot.closest('.shot').classList.add('is-phone');
  }

  // ---- 2. The Android menu is a <details>; also close it on a click elsewhere,
  // on Escape, and after a choice. ----
  var picks = document.querySelectorAll('details.pick');
  if (picks.length) {
    document.addEventListener('click', function (event) {
      Array.prototype.forEach.call(picks, function (menu) {
        if (menu.open && (!menu.contains(event.target) || event.target.closest('.pick-menu a'))) menu.open = false;
      });
    });
    document.addEventListener('keydown', function (event) {
      if (event.key !== 'Escape') return;
      Array.prototype.forEach.call(picks, function (menu) {
        if (!menu.open) return;
        menu.open = false;
        menu.querySelector('summary').focus();
      });
    });
  }

  // ---- 3. Point the download buttons at the newest release's files. ----
  // Without this (or if GitHub can't be reached) they keep their fallback links.
  var buttons = document.querySelectorAll('[data-asset]');
  if (!buttons.length || !window.fetch) return;

  var patterns = { windows: /setup.*\.exe$/i, android: /\.apk$/i };

  // "Version 2.2.3, 41.2 MB" (or "版本 2.2.3，41.2 MB" on the Chinese pages).
  function versionLine(tag, bytes) {
    var number = String(tag).replace(/^v/i, '');
    var size = (bytes / (1024 * 1024)).toFixed(1) + ' MB';
    return /^zh/i.test(document.documentElement.lang)
      ? '版本 ' + number + '，' + size
      : 'Version ' + number + ', ' + size;
  }

  fetch('https://api.github.com/repos/' + REPO + '/releases?per_page=10', {
    headers: { Accept: 'application/vnd.github+json' }
  })
    .then(function (response) {
      if (!response.ok) throw new Error('HTTP ' + response.status);
      return response.json();
    })
    .then(function (releases) {
      var published = releases.filter(function (release) { return !release.draft; });
      Array.prototype.forEach.call(buttons, function (button) {
        var pattern = patterns[button.getAttribute('data-asset')];
        if (!pattern) return;
        for (var i = 0; i < published.length; i++) {
          var asset = (published[i].assets || []).filter(function (a) { return pattern.test(a.name); })[0];
          if (!asset || String(asset.browser_download_url).indexOf('https://github.com/') !== 0) continue;
          button.href = asset.browser_download_url;
          var label = button.querySelector('.btn-label');
          if (label && button.hasAttribute('data-label-ready')) {
            label.textContent = button.getAttribute('data-label-ready');
            button.classList.add('is-ready');
          }
          var version = button.closest('.dl') && button.closest('.dl').querySelector('.js-version');
          if (version) version.textContent = versionLine(published[i].tag_name, asset.size);
          break;
        }
      });
    })
    .catch(function () { /* keep the fallback links */ });
})();
