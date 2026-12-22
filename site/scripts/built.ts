import { existsSync, readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { shareImage } from '../src/lib/share';

const html = (out: string) => readdirSync(out, { recursive: true, encoding: 'utf8' }).filter((f) => f.endsWith('.html'));

const isRedirect = (content: string) => content.includes('http-equiv="refresh"');

/** Why `url`, a path of the built site, leads nowhere: no such page, or no such anchor on it. */
function dead(out: string, url: string): string | undefined {
    const [address, hash] = url.split('#');
    const clean = decodeURI(address.split('?')[0]);
    const candidates = clean.endsWith('/') ? [join(out, clean, 'index.html')] : [join(out, clean), join(out, clean, 'index.html')];
    const file = candidates.find((c) => existsSync(c));
    if (!file) return 'no such page';
    if (hash && file.endsWith('.html') && !readFileSync(file, 'utf8').includes(`id="${decodeURIComponent(hash)}"`)) return `no #${hash} there`;
}

/** The docs' link validator never reads the landing page, nor any link outside a page's Markdown, nor where a redirect leads. */
export function checkBuiltLinks(dir: URL) {
    const out = fileURLToPath(dir);
    const broken: string[] = [];
    for (const file of html(out)) {
        const content = readFileSync(join(out, file), 'utf8');
        const urls = [...content.matchAll(/\s(?:href|src)="(\/[^/"][^"]*|\/)"/g)].map((m) => m[1]);
        if (isRedirect(content)) urls.push(...[...content.matchAll(/content="0;url=(\/[^"]*)"/g)].map((m) => m[1]));
        for (const url of urls) {
            if (url.startsWith('/pagefind/') || url === '/sitemap-index.xml') continue;
            const why = dead(out, url);
            if (why) broken.push(`${file}: ${url} (${why})`);
        }
    }
    if (broken.length) throw new Error(`Links to nothing in the built site:\n${[...new Set(broken)].join('\n')}`);
}

/** The README's and the reference's links into the site, and the site's links into the repo's files: nothing else reads them. */
export function checkRepoLinks(dir: URL, site: string, repo: string) {
    const out = fileURLToPath(dir);
    const root = fileURLToPath(new URL('../../', import.meta.url));
    const broken: string[] = [];
    for (const file of [
        'README.md',
        ...readdirSync(join(root, 'docs'))
            .filter((f) => f.endsWith('.md'))
            .map((f) => `docs/${f}`),
    ]) {
        for (const [url] of readFileSync(join(root, file), 'utf8').matchAll(new RegExp(`${site.replaceAll('.', '\\.')}[^\\s)"'<>\\]]*`, 'g'))) {
            const path = url.slice(site.length).replace(/[.,:;]+$/, '') || '/';
            const why = dead(out, path);
            const at = join(out, path.replace(/[?#].*$/, ''), 'index.html');
            if (why) broken.push(`${file}: ${url} (${why})`);
            else if (existsSync(at) && isRedirect(readFileSync(at, 'utf8'))) broken.push(`${file}: ${url} (moved: link where it redirects)`);
        }
    }
    const files = `${repo}/blob/main/`;
    for (const page of html(out)) {
        for (const [, target, hash] of readFileSync(join(out, page), 'utf8').matchAll(new RegExp(`(?:href="|url=)${files}([^"#]+)(?:#([^"]*))?"`, 'g'))) {
            const path = join(root, target);
            if (!existsSync(path)) broken.push(`${page}: ${files}${target} (no such file in the repo)`);
            else if (hash && target.endsWith('.md') && !anchors(readFileSync(path, 'utf8')).includes(hash))
                broken.push(`${page}: ${target}#${hash} (no such heading)`);
        }
    }
    if (broken.length) throw new Error(`Links to nothing between the site and the repo:\n${[...new Set(broken)].join('\n')}`);
}

/** GitHub's anchors for a Markdown file's headings. */
const anchors = (markdown: string) =>
    [...markdown.replace(/^```[\s\S]*?^```/gm, '').matchAll(/^#{1,6} (.+)$/gm)].map((m) =>
        m[1]
            .toLowerCase()
            .replace(/[^\p{L}\p{N} _-]/gu, '')
            .replace(/ /g, '-'),
    );

/** Starlight marks the current page in the menu alone: a page of the guide with no mark is one the menu doesn't hold. */
export function checkMenu(dir: URL) {
    const out = fileURLToPath(dir);
    const lost = html(out)
        .filter((f) => f.startsWith('docs/'))
        .filter((f) => {
            const content = readFileSync(join(out, f), 'utf8');
            return !isRedirect(content) && !content.includes('aria-current="page"');
        });
    if (lost.length) throw new Error(`Pages the menu in astro.config.ts doesn't hold:\n${lost.join('\n')}`);
}

export function checkShareImage(dir: URL, site: string) {
    const out = fileURLToPath(dir);
    const image = new URL(shareImage.path, site).href;
    const missing = readdirSync(out, { recursive: true, encoding: 'utf8' })
        .filter((f) => f.endsWith('.html'))
        .filter((f) => {
            const content = readFileSync(join(out, f), 'utf8');
            return !isRedirect(content) && !content.includes(`property="og:image" content="${image}"`);
        });
    if (missing.length) throw new Error(`Pages without the share image ${image}:\n${missing.join('\n')}`);
    if (!existsSync(join(out, shareImage.path))) throw new Error(`${shareImage.path} is not in the built site: run \`bun run og\` and commit public/og.png`);
}

/** The custom domain, from `site`: site.yml's deploy checks it against the one Pages serves. */
export function writeCname(dir: URL, site: string) {
    writeFileSync(new URL('CNAME', dir), `${new URL(site).hostname}\n`);
}
