// Builds Sources/CCDesk/Resources/phrases.json from the upstream zh-CN catalogs.
// Run from the folder that holds cc-desk-tunnel:
//   node ccdesk-ios/tools/make-phrases.mjs ./cc-desk-tunnel
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const repo = process.argv[2] ?? join(here, '..', '..', 'cc-desk-tunnel');
const locales = join(repo, 'packages', 'i18n', 'src', 'locales', 'zh-CN');

// The namespaces the service writes phrases in. `session` and `service` cover every
// phrase a client is handed (connection errors, run reasons, tool states, plans).
const namespaces = ['service', 'session', 'common', 'account', 'nav'];

function flatten(value, prefix) {
  const out = {};
  if (value && typeof value === 'object' && !Array.isArray(value)) {
    for (const [key, child] of Object.entries(value)) {
      Object.assign(out, flatten(child, prefix ? `${prefix}.${key}` : key));
    }
  } else if (typeof value === 'string') {
    out[prefix] = value;
  }
  return out;
}

const catalog = {};
for (const name of namespaces) {
  const text = readFileSync(join(locales, `${name}.json`), 'utf8');
  for (const [key, value] of Object.entries(flatten(JSON.parse(text), ''))) {
    catalog[`${name}:${key}`] = value;
  }
}

const target = join(here, '..', 'Sources', 'CCDesk', 'Resources', 'phrases.json');
mkdirSync(dirname(target), { recursive: true });
writeFileSync(target, `${JSON.stringify(catalog, null, 0)}\n`, 'utf8');
console.log(`wrote ${Object.keys(catalog).length} phrases to ${target}`);
