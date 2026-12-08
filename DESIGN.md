# ClipLink website design

The site in `site/` is a download page plus two short policy pages. The values live as CSS variables in `site/assets/style.css`.

## Direction

A download page, not a landing page. The home page has the app icon, the name, one line saying what ClipLink does, a download cell for each platform, one real screenshot and a row of small footer links. At 1440 px it all fits on one screen. There are no feature sections, no FAQ and no "how it works". Keep the home page body under about 40 words besides platform names and button labels.

Not used, because they make a page look generated: purple or blue gradients, glows and blobs, three-card icon grids, rounded corners on everything, fake device mockups, offset drop blocks, and slogan copy.

## Colour

Warm greys from the app icon's taupe, with one peach accent from its front square.

| Token | Light | Dark | Role |
|---|---|---|---|
| `--bg` | `#f5f2ee` | `#161412` | page |
| `--surface` | `#fffdfa` | `#1f1c19` | platform cells, menu |
| `--text` | `#1c1916` | `#f1ece6` | text, outlined buttons |
| `--muted` | `#5c554e` | `#aaa198` | secondary text, footer links |
| `--line` / `--line-strong` | `#d9d2ca` / `#b4aaa0` | `#36312c` / `#544c45` | rules, screenshot frame |
| `--accent` | `#e2946b` | `#e59a72` | the visitor's button and bar |
| `--accent-ink` | `#1c0f08` | `#1c0f08` | text on the accent |
| `--accent-text` | `#93421c` | `#f0aa85` | stage tags, links in text, focus ring |

Light and dark follow `prefers-color-scheme`. All text pairs pass WCAG AA.

## Type and shape

System fonts only. The name is the one big element (`clamp(2.5rem, ..., 4rem)`, weight 750, tight tracking, none in Chinese). Everything else is 14 to 21 px. Edges are square; only the app icon is rounded. Spacing is a 4/8/12/16/24/32/48/72 px scale.

## Components

- **Platform cells:** a ruled table. Phones: one row per platform, button on the right. From 720 px: four equal cells with the button at the bottom, so the four buttons share a baseline. Each cell has the platform name, a stage tag (Beta, Alpha) if any, the minimum system and the version. The version for Windows and Android comes from the GitHub lookup in `site.js`.
- **The visitor's platform:** its button is filled with the accent and the rest are outlined, plus a 3 px accent bar on top of its cell. This is the only marker. On phones its row also moves to the top (CSS `order`). A `#dl-<platform>` link gets the same look through `:target`.
- **Windows note:** the "not signed yet" line sits under the cell row, one small line, so the cells stay the same height.
- **Android:** one "Get app" button that is a `<details>` menu with "Download APK" and "Google Play alpha". Works without script.
- **Screenshot:** one, in a 1 px rule. Windows by default and without script; a phone visitor gets their own platform's screenshot.
- **Footer:** one row of links that wraps with even gaps, left aligned, 44 px tall targets.
- **Text pages:** a thin header (icon and name linking home, language link), a 46 rem column, short sections, an accent rule beside the one summary paragraph.

## Rules

Responsive at 360, 768, 1024 and 1440 px with no horizontal scroll. Tap targets at least 44 px. Visible focus ring and a skip link. Nothing moves, and reduced motion is respected anyway. No requests to other sites except the GitHub release lookup. Content works without JavaScript.
