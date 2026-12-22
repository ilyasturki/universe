---
title: Share an add-on
description: Pack your feature, store or theme and propose it for the list.
---

You need a public repository on GitHub.

1. Download the example theme. For a feature, write `module` instead of `theme`. For a store, `source`.

   ```sh
   curl -L https://github.com/ilyasturki/universe/archive/main.tar.gz | tar xz --strip-components=2 universe-main/examples/theme
   ```

2. Change `id`, `name`, `description`, `author` and `license` in its `.toml` file. Set `homepage` to your repository, like `https://github.com/you/my-theme`.
3. For a theme, replace `screenshot.png` with a PNG or JPEG of yours.
4. Pack its folder:

   ```sh
   universe extension pack ./theme
   ```

   It lists the files it took. Hidden ones stay out. It refuses a file that holds a password or a key, and names it.

5. Create a release on your repository, tagged `v1.0.0` for version `1.0.0`. Attach the archive, and the picture of a theme.
6. Send the proposal on the page `pack` opened.

It shows in [the list](/docs/add-ons/#the-list) once accepted.

For a new version, raise `version`, pack again, make its release and send a new proposal.
