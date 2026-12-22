---
title: Share an add-on
description: Pack your feature, store or theme and propose it for the list.
---

Start from the example of its kind: [feature](https://github.com/ilyasturki/universe/tree/main/examples/module), [store](https://github.com/ilyasturki/universe/tree/main/examples/source) or [theme](https://github.com/ilyasturki/universe/tree/main/examples/theme).

1. Change `id`, `name`, `description` and `author` in its `.toml` file. Set `version`, `license` and `homepage`.
2. Pack its folder:

   ```sh
   universe extension pack ./my-add-on
   ```

3. Attach the files it wrote to a release on GitHub. The `.toml` file stays out.
4. Send the proposal on the page that opened.

It shows in [the list](/docs/add-ons/#the-list) once accepted.

For a new version, raise `version`, pack again and send a new proposal.
