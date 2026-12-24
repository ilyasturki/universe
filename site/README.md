# The site

universe.t2d.studio: the landing page and the player's guide, built with Astro and Starlight. It documents the latest release.

```sh
just site          # build into site/dist
just site dev      # the same, served with live reload
just site preview  # serve site/dist
just docs-media fetch   # the screenshots and clips, from the site-media branch (placeholders without them)
```

## What goes where

- The site is for players. Commands, config, Nix options and developer docs live on GitHub: `docs/reference.md` and `docs/*.md`.
- `src/pages/index.astro`: the landing page, one living room the scroll moves through: the library, a game, the looks, a Steam Deck, the install commands (`src/landing/installs.ts`). `src/landing/scene.js` drives it, its pictures are in `public/landing/`, its games are named in `scene.js` (Paper Kites, the one played on the page, is made up).
- `src/content/docs/docs/`: the guide. `.mdx` only for a page that shows a screenshot or a clip.
- `astro.config.ts`: the menu, written by hand, two levels and about 22 links.
- `scripts/redirects.ts`: every address the site has had. A page that goes away gets a line there.
- `changelog.md` is generated from `CHANGELOG.md` and gitignored.
- Every game shown, on the landing page, in a screenshot or in a clip, is sold DRM-free, on GOG or itch.io. The recordings' ones are the `DRM_FREE` list of `tools/showcase-profile`.
- `media/takes.toml`, and `media/takes/<look>.toml` for a look's own: every screenshot and clip, recorded by `just docs-media record` at each release.
- `og/card.html`: the link-preview card. `just site og` renders it to `public/og.png`, which is committed (needs chromium).

## Writing a page

Very simple to read. It shows all there is, without going into detail.

- Start with the verb: what to press, what happens.
- One fact per line. Sentences under 20 words.
- Name things as the Universe look shows them. The other looks get said once, in Looks.
- No error messages the app already shows, no internals: timings, paths, config keys, kernel notes, former names.
- An edge case stays only when a player would otherwise be stuck.
- Each fact lives on one page. The others link to it.
- One picture near the top beats a paragraph.
- A change adds a line where its fact lives, and cuts one if the page grows.

A user-facing change updates its page, and its take when the screen changed, in the same commit. Copy follows the writing skill: no em or en dashes, no filler.

## What the build checks

- Each section of the app's Settings (`ui/universe_ui/qml/ui/Sections.js`) has a heading in `settings/index.mdx`, named as the app names it.
- Every page under `/docs/` is in the menu.
- No page stands at an address `scripts/redirects.ts` sends elsewhere.
- Links are absolute (`/docs/running/runners/`) and land on a page and an anchor that exist, redirects included.
- The site links of `README.md` and `docs/*.md` land on a real page, not a redirect. The site's GitHub links to repo files exist.
- Every page names the share image `og.png`.
- `<Shot name="…" />` and `<Clip name="…" />` name a take, written literally. A take not recorded yet shows a placeholder; `DOCS_STRICT=1` (the release deploy) refuses one.
