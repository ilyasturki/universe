import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

type Section = { id: string; name: string };

const sections = new URL('../../ui/universe_ui/qml/ui/Sections.js', import.meta.url);
const page = new URL('../src/content/docs/docs/settings/index.mdx', import.meta.url);

export function checkSettings() {
    const list = runInNewContext(`${readFileSync(sections, 'utf8').replace('.pragma library', '')}\nlist`) as Section[];
    const headings = new Set(readFileSync(page, 'utf8').split('\n'));
    const problems = list
        .filter((s) => !headings.has(`## ${s.name}`))
        .map((s) => `Settings › ${s.name} (${s.id}) has no heading: write "## ${s.name}" in src/content/docs/docs/settings/index.mdx`);
    if (problems.length) throw new Error(`The Settings page and ui/universe_ui/qml/ui/Sections.js disagree:\n${problems.join('\n')}`);
}
