import { existsSync, readdirSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { dirname, extname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const repositoryRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const fixedDocuments = [
  'README.md',
  'apps/admin/README.md',
  'apps/backend/README.md',
  'apps/harmony/README.md',
  'infra/README.md',
  'packages/shared/README.md',
];
function collectMarkdownFiles(absoluteDirectory, relativeDirectory) {
  const documents = [];
  for (const entry of readdirSync(absoluteDirectory, { withFileTypes: true })) {
    const relativePath = join(relativeDirectory, entry.name);
    if (entry.isDirectory()) {
      documents.push(...collectMarkdownFiles(join(absoluteDirectory, entry.name), relativePath));
    } else if (entry.isFile() && extname(entry.name).toLowerCase() === '.md') {
      documents.push(relativePath);
    }
  }
  return documents;
}

const repositoryDocs = collectMarkdownFiles(join(repositoryRoot, 'docs'), 'docs');
const documents = [...fixedDocuments, ...repositoryDocs];
const failures = [];
let checkedLinks = 0;

for (const relativeDocument of documents) {
  const absoluteDocument = join(repositoryRoot, relativeDocument);
  const markdown = await readFile(absoluteDocument, 'utf8');
  const linkPattern = /!?\[[^\]]*\]\(([^)]+)\)/g;
  for (const match of markdown.matchAll(linkPattern)) {
    let target = match[1].trim();
    if (target.startsWith('<') && target.endsWith('>')) {
      target = target.slice(1, -1);
    }
    if (
      target.length === 0 ||
      target.startsWith('#') ||
      /^(?:https?:|mailto:|tel:|data:)/i.test(target)
    ) {
      continue;
    }

    const localTarget = decodeURIComponent(target.split('#', 1)[0]);
    const absoluteTarget = localTarget.startsWith('/')
      ? localTarget
      : resolve(dirname(absoluteDocument), localTarget);
    checkedLinks += 1;
    if (!existsSync(absoluteTarget)) {
      failures.push(`${relativeDocument}: ${target}`);
    }
  }
}

if (failures.length > 0) {
  console.error('Active documentation contains broken local links:');
  for (const failure of failures) {
    console.error(`- ${failure}`);
  }
  process.exit(1);
}

console.log(`Documentation links passed: ${documents.length} files, ${checkedLinks} local links.`);
