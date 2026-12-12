# site/

The ClipLink website, published to GitHub Pages by `.github/workflows/pages.yml` whenever `site/` changes on `main`. Plain HTML, CSS and one small script: no build step, no frameworks, no web fonts.

- `index.html` - the download page: icon, name, one line, a cell per platform, one screenshot, footer links. `privacy.html` and `code-signing-policy.html` are the policy pages.
- `zh/` - the same three pages in Simplified Chinese. Change a page, change its twin. A small inline script at the top of every page's `<head>` opens it in the browser's language on the first visit; the language links add `?lang=` so a visitor's choice is remembered.
- `assets/style.css` - the whole design. The rules are in `DESIGN.md` at the repo root.
- `assets/site.js` - marks the visitor's platform (filled button and an accent rule; the rows keep their order), swaps in their platform's screenshot, closes the Android menu on a click elsewhere or Escape, and points the Windows and Android downloads at the newest release's files via GitHub's public API (showing the version and size). The page works without it.
- `assets/shot-*.webp` - real screenshots (Windows, Android, HarmonyOS, iOS). Replace them when the UI changes and keep the file names; the sizes are in the `<img>` tag and its `data-*` attributes.
- `pair/index.html` - the page a pairing QR code points at (`https://cliplink.uaena.io/pair/#<info>`). With the app installed the phone opens the app and never gets here; without it, this page sends the visitor straight to the home page (the pairing info after the `#` is not sent to the server and `location.replace` leaves it out of the history). It is `noindex`.
- `.well-known/` - what lets each system open `/pair` in the installed app: `assetlinks.json` (Android: the package `io.uaena.cliplink` and the SHA-256 of the signing certificate - **add the release key's before a release**; debug builds are `io.uaena.cliplink.debug` and are not listed, so they don't open `/pair` links by themselves), `apple-app-site-association` (iOS) and `applinking.json` (HarmonyOS). `.nojekyll` keeps this folder served. See the platform READMEs.

Links are relative. Preview with `python -m http.server` from this folder.

Download links: the Windows button falls back to the releases page and the Android APK to the fixed v2.0.0 file until the script finds the newest release. While Google Play is an alpha test, its link is the tester sign-up page (`play.google.com/apps/testing/io.uaena.cliplink`) and says "alpha"; when it moves to open testing or production, point it at `play.google.com/store/apps/details?id=io.uaena.cliplink` and drop "alpha", in both languages. HarmonyOS links to the AppGallery page; update its version line by hand. When a TestFlight link exists, update the iOS cell in both languages. Once Windows releases are signed, remove the "not signed yet" line and update the code signing policy's status paragraph.
