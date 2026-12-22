---
title: "universe set"
description: "Set game keys: runner=dolphin proton=proton-em options.fullscreen=false capture.cursor=true hidden=true"
editUrl: false
sidebar:
  label: "set"
  order: 19
---

Set game keys: runner=dolphin proton=proton-em options.fullscreen=false capture.cursor=true hidden=true

```text
Usage: universe set [OPTIONS] <NAME> [PAIRS]...
```

## Arguments

- `<NAME>`: Game: exact id, then whole word, substring or path.
- `[PAIRS]...`: key=value; launch keys (`universe launch-keys`) need no `launch.` prefix, a runner option is options.\<key\>; the installed version is version.pin (said by hand), version.probe (@\<file\> or @\<file\>:\<regex\>, where the files hold it), version.switch\_title\_id, version.seen (the upstream build taken as installed), version.seen\_installed (the version installed then) and version.final=true (no update flagged).
