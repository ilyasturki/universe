import { existsSync } from 'node:fs';

const github = 'https://github.com/ilyasturki/universe/blob/main/docs';

const moved: Record<string, string[]> = {
    '/docs/getting-started/install/#update': ['getting-started/update-uninstall'],
    '/docs/using/getting-around/#library': ['using/home-library'],
    '/docs/using/media/#stats': ['using/stats'],
    '/docs/using/media/#screenshots': ['add-ons/screenshots'],
    '/docs/using/media/#video-capture': ['add-ons/video-capture'],
    '/docs/using/media/#play-journal': ['add-ons/play-journal'],
    '/docs/library/stores/#gog': ['library/gog'],
    '/docs/library/stores/#steam': ['library/steam'],
    '/docs/library/stores/#epic-games': ['library/epic'],
    '/docs/library/stores/#itchio': ['library/itch'],
    '/docs/library/add-a-game/#from-other-launchers': ['library/lutris-heroic'],
    '/docs/library/add-a-game/#emulated-games': ['library/emulated'],
    '/docs/library/add-a-game/#recompiled-n64-games': ['running/recomps'],
    '/docs/settings/#storage': ['library/disk-space'],
    '/docs/controllers/supported/#button-setup': ['controllers/button-setup'],
    '/docs/controllers/supported/#macros': ['controllers/macros'],
    '/docs/controllers/supported/#bluetooth': ['controllers/bluetooth'],
    '/docs/controllers/emulator-controls/#virtual-pads': ['add-ons/virtual-pads'],
    '/docs/controllers/emulator-controls/#retroachievements': ['add-ons/retroachievements'],
    '/docs/controllers/emulator-controls/#console-trophies': ['add-ons/ps3-trophies'],
    '/docs/running/runners/': ['running/launch-settings'],
    '/docs/running/runners/#resolution-hdr-and-frame-rate': ['running/gamescope'],
    '/docs/running/troubleshooting/#game-fixes': ['running/game-fixes'],
    '/docs/running/troubleshooting/': ['running/environment'],
    '/docs/add-ons/': ['add-ons/installing'],
    '/docs/add-ons/#themes': ['add-ons/themes'],
    [`${github}/api.md`]: ['developers/api'],
    [`${github}/frontends.md`]: ['developers/frontends'],
    [`${github}/extensions.md`]: ['developers/extensions'],
    [`${github}/reference.md#launch-settings`]: ['reference/launch-keys'],
    [`${github}/reference.md#runners`]: ['reference/runners'],
    [`${github}/api.md#configtoml`]: ['reference/config'],
    [`${github}/reference.md#nix-options`]: ['reference/nix'],
    [`${github}/reference.md#commands`]: [
        '',
        ...(
            'achievements add bluetooth component config controller data discover doctor extension info install journal launch-keys library links lock ' +
            'login logs ls media migrate module network output play recordings rescan restore rm runner saves scan screenshot screenshots search ' +
            'sessions set setup source sources stats status steam stop storage uninstall update'
        ).split(' '),
    ].map((command) => `reference/cli${command && `/${command}`}`),
};

// The settings sections, one page each until they became one; the slugs are Starlight's for the headings.
const settings = {
    stores: 'stores',
    downloads: 'downloads',
    controller: 'controller',
    'game-defaults': 'game-defaults',
    'emulators-proton': 'emulators--proton',
    features: 'features',
    artwork: 'artwork',
    appearance: 'appearance',
    accessibility: 'accessibility',
    network: 'network',
    bluetooth: 'bluetooth',
    sound: 'sound',
    performance: 'performance',
    storage: 'storage',
    security: 'security',
    'system-check': 'system-check',
    about: 'about',
};

/** Every address the site has had, to where its content went. */
export const redirects: Record<string, string> = Object.fromEntries([
    ...Object.entries(moved).flatMap(([to, from]) => from.map((page) => [`/docs/${page}`, to])),
    ...Object.entries(settings).map(([page, anchor]) => [`/docs/settings/${page}`, `/docs/settings/#${anchor}`]),
]);

/** A page where a redirect stands only gets a warning from Astro, and the redirect is published over it. */
export function checkRedirects(content: URL) {
    const hidden = Object.keys(redirects)
        .flatMap((from) => ['.md', '.mdx', '/index.md', '/index.mdx'].map((end) => `.${from}${end}`))
        .filter((file) => existsSync(new URL(file, content)));
    if (hidden.length) throw new Error(`Pages at an address scripts/redirects.ts sends elsewhere:\n${hidden.join('\n')}`);
}
