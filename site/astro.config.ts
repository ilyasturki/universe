import { readFileSync } from 'node:fs';
import starlight from '@astrojs/starlight';
import type { AstroIntegration } from 'astro';
import { defineConfig } from 'astro/config';
import starlightLinksValidator from 'starlight-links-validator';
import { checkBuiltLinks, checkMenu, checkRepoLinks, checkShareImage, writeCname } from './scripts/built';
import { generate, generatedFrom } from './scripts/generate';
import { checkRedirects, redirects } from './scripts/redirects';
import { checkSettings } from './scripts/settings';
import { shareTags } from './src/lib/share';

const site = 'https://universe.ilyasturki.com';
const repo = 'https://github.com/ilyasturki/universe';
const cargo = readFileSync(new URL('../Cargo.toml', import.meta.url), 'utf8');
const version = /^\[workspace\.package\][^[]*?^version = "([^"]+)"/ms.exec(cargo)?.[1] ?? 'unknown';
const umami = process.env.UMAMI_WEBSITE_ID;
const index = process.env.UNIVERSE_EXTENSIONS_INDEX || 'https://raw.githubusercontent.com/ilyasturki/universe-extensions/index/index.json';

const universe: AstroIntegration = {
    name: 'universe',
    hooks: {
        'astro:config:setup': ({ command, addWatchFile }) => {
            if (command === 'preview') return;
            checkSettings();
            generate();
            checkRedirects(new URL('./src/content/docs/', import.meta.url));
            for (const file of generatedFrom) addWatchFile(file);
        },
        'astro:build:done': ({ dir }) => {
            checkBuiltLinks(dir);
            checkMenu(dir);
            checkRepoLinks(dir, site, repo);
            checkShareImage(dir, site);
            writeCname(dir, site);
        },
    },
};

export default defineConfig({
    site,
    trailingSlash: 'always',
    redirects,
    vite: {
        define: {
            __UNIVERSE_VERSION__: JSON.stringify(version),
            __UNIVERSE_REPO__: JSON.stringify(repo),
            __UMAMI_WEBSITE_ID__: JSON.stringify(umami ?? ''),
            __UNIVERSE_INDEX__: JSON.stringify(index),
        },
        server: { fs: { allow: ['..'] } },
    },
    integrations: [
        universe,
        starlight({
            title: 'Universe',
            description: 'A game launcher for Linux you drive with a controller, from the couch or on a Steam Deck.',
            logo: { light: '../brand/universe-lockup.svg', dark: '../brand/universe-lockup-dark.svg', replacesTitle: true },
            favicon: '/favicon.svg',
            social: [{ icon: 'github', label: 'GitHub', href: repo }],
            customCss: ['@fontsource-variable/archivo', './src/styles/docs.css'],
            components: { Footer: './src/components/Footer.astro' },
            head: [
                ...shareTags(site).map((attrs) => ({ tag: 'meta' as const, attrs })),
                ...(umami
                    ? [
                          {
                              tag: 'script' as const,
                              attrs: {
                                  src: 'https://analytics.ilyasturki.com/script.js',
                                  'data-website-id': umami,
                                  'data-domains': new URL(site).hostname,
                                  defer: true,
                              },
                          },
                      ]
                    : []),
            ],
            plugins: [starlightLinksValidator()],
            sidebar: [
                { label: 'Overview', slug: 'docs' },
                {
                    label: 'Start',
                    items: [
                        'docs/getting-started/install',
                        'docs/getting-started/first-run',
                        'docs/getting-started/steam-deck',
                        'docs/getting-started/universe-session',
                    ],
                },
                {
                    label: 'Play',
                    items: [
                        'docs/using/getting-around',
                        'docs/using/game-page',
                        'docs/using/playing',
                        'docs/using/media',
                        'docs/using/looks',
                        'docs/using/universe-desktop',
                    ],
                },
                { label: 'Library', items: ['docs/library/stores', 'docs/library/add-a-game', 'docs/library/saves', 'docs/library/artwork'] },
                {
                    label: 'Setup',
                    items: [
                        'docs/controllers/supported',
                        'docs/controllers/emulator-controls',
                        'docs/running/runners',
                        'docs/running/troubleshooting',
                        'docs/add-ons',
                        'docs/add-ons/share',
                    ],
                },
                'docs/settings',
                'docs/changelog',
            ],
        }),
    ],
});
