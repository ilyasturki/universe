---
title: Share an add-on
description: Pack your feature, store or theme and propose it for the list.
---

You need a public repository on GitHub for it.

1. Get the example to start from, here the theme. For a feature or a store, write `module` or `source` instead of `theme`.

   ```sh
   curl -L https://github.com/ilyasturki/universe/archive/main.tar.gz | tar xz --strip-components=2 universe-main/examples/theme
   ```

2. Change `id`, `name`, `description`, `author` and `license` in its `.toml` file. Set `homepage` to your repository, like `https://github.com/you/my-theme`.
3. For a theme, replace `screenshot.png` with a picture of yours, PNG or JPEG.
4. Pack its folder:

   ```sh
   universe extension pack ./theme
   ```

   It lists what it packed. Hidden files stay out.

5. On your repository, create a release. Its tag is `v` and your version: `v1.0.0` for `1.0.0`. Attach the files `pack` names under step 1.
6. Send the proposal on the page `pack` opened.

It shows in [the list](/docs/add-ons/#the-list) once accepted.

For a new version, raise `version`, pack again, make its release and send a new proposal.
