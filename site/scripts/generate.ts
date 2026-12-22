import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../../', import.meta.url));
const docs = fileURLToPath(new URL('../src/content/docs/docs/', import.meta.url));

export const generatedFrom = [join(root, 'CHANGELOG.md')];

export function generate() {
    const favicon = fileURLToPath(new URL('../public/favicon.svg', import.meta.url));
    mkdirSync(dirname(favicon), { recursive: true });
    copyFileSync(join(root, 'ui/icons/hicolor/scalable/apps/universe-ui.svg'), favicon);
    const body = readFileSync(join(root, 'CHANGELOG.md'), 'utf8')
        .replace(/^# .*\n+/, '')
        .trim();
    writeFileSync(join(docs, 'changelog.md'), `---\ntitle: Changelog\ndescription: What each Universe release changed.\npagefind: false\n---\n\n${body}\n`);
}
