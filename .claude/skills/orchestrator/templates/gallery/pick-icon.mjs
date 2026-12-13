// Prints the absolute PNG path of the icon for a project or a role. No dependencies, no model calls.
// Usage: node pick-icon.mjs "<project name>" ["<description>"] [--catalog <path>]
//        node pick-icon.mjs --role super|sub|worker [--catalog <path>]
// Exit codes: 0 printed a path, 1 catalog or icon file problem, 2 wrong arguments.
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

const USAGE = 'usage: pick-icon.mjs "<project name>" ["<description>"] [--catalog <path>]\n       pick-icon.mjs --role super|sub|worker [--catalog <path>]';
const PICKABLE_ROLES = ['super', 'sub', 'worker'];

function stop(code, message) {
  console.error(message);
  process.exit(code);
}

function readArguments() {
  let parsed;
  try {
    parsed = parseArgs({ allowPositionals: true, options: { role: { type: 'string' }, catalog: { type: 'string' } } });
  } catch (error) {
    stop(2, `${error.message}\n${USAGE}`);
  }
  const { values: { role, catalog }, positionals } = parsed;
  if (role !== undefined && (!PICKABLE_ROLES.includes(role) || positionals.length)) stop(2, USAGE);
  if (role === undefined && (!positionals[0]?.trim() || positionals.length > 2)) stop(2, USAGE);
  return { role, catalog, name: positionals[0], description: positionals[1] ?? '' };
}

// The catalog sits next to this script (gallery copy) or one folder up (repository).
function findCatalog(given) {
  if (given) return path.resolve(given);
  const here = path.dirname(fileURLToPath(import.meta.url));
  const beside = path.join(here, 'catalog.json');
  return fs.existsSync(beside) ? beside : path.join(here, '..', 'catalog.json');
}

// Lowercase words of three letters or more, plurals also in the singular.
function words(text) {
  const found = text.replace(/([a-z])([A-Z])/g, '$1 $2').toLowerCase().split(/[^a-z0-9]+/).filter(w => w.length >= 3);
  return new Set(found.flatMap(w => (w.length > 3 && w.endsWith('s') ? [w, w.slice(0, -1)] : [w])));
}

// A word from the project name counts double a word from the description.
function score(icon, nameWords, descriptionWords) {
  const iconWords = words([icon.name, ...icon.keywords].join(' '));
  let total = 0;
  for (const word of iconWords) total += nameWords.has(word) ? 2 : descriptionWords.has(word) ? 1 : 0;
  return total;
}

const hashIndex = (text, length) => crypto.createHash('sha256').update(text).digest().readUInt32BE(0) % length;

function pickForProject(icons, name, description) {
  const candidates = icons.filter(i => i.role === 'none').sort((a, b) => (a.name < b.name ? -1 : 1));
  if (!candidates.length) return undefined;
  const nameWords = words(name), descriptionWords = words(description);
  const scores = candidates.map(icon => score(icon, nameWords, descriptionWords));
  const best = Math.max(...scores);
  const tied = candidates.filter((_, i) => scores[i] === best);
  return tied[hashIndex(name.trim().toLowerCase(), tied.length)];
}

const { role, catalog, name, description } = readArguments();
const catalogFile = findCatalog(catalog);
let icons;
try {
  ({ icons } = JSON.parse(fs.readFileSync(catalogFile, 'utf8')));
} catch (error) {
  stop(1, `cannot read catalog ${catalogFile}: ${error.message}`);
}
if (!Array.isArray(icons)) stop(1, `catalog ${catalogFile} has no "icons" list`);
const icon = role ? icons.find(i => i.role === role) : pickForProject(icons, name, description);
if (!icon) stop(1, role ? `no icon with role ${role} in ${catalogFile}` : `no icon to pick in ${catalogFile}`);
const png = path.resolve(path.dirname(catalogFile), icon.png);
if (!fs.statSync(png, { throwIfNoEntry: false })?.isFile()) stop(1, `icon file is missing or not a regular file: ${png}`);
console.log(png);
