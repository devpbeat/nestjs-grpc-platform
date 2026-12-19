#!/usr/bin/env node
// Creates a service from templates/service. The folders there mirror the repository.
// Usage: new-service.mjs <name>
import { cpSync, existsSync, globSync, mkdtempSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { builtinModules } from 'node:module';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
const name = process.argv[2] ?? '';
const targets = [`services/${name}`, `proto/referrals/${name}`, `db/${name}`];

const RESERVED = new Set([
  // Databases that every Postgres cluster has.
  'app', 'postgres', 'template0', 'template1',
  // Platform components and the parent Protobuf package.
  'kubernetes', 'temporal', 'referrals',
  // Would hide google.protobuf inside the new package.
  'google',
  // Exists on every JavaScript object, so the gRPC loader would not find the package.
  'constructor',
  // npm does not accept the names of Node.js modules.
  ...builtinModules,
]);

function problem() {
  if (!name) return 'a name is required: make new-service name=notifier';
  // Kubernetes allows no underscore, Protobuf no dash, and npm no uppercase. This is what is left.
  // Longer names would wrap lines in the generated code, which then differs from the template.
  if (!/^[a-z][a-z0-9]{1,24}$/.test(name)) {
    return 'a name has 2 to 25 lowercase letters and digits, and starts with a letter';
  }
  if (RESERVED.has(name)) return `"${name}" is reserved`;
  const taken = targets.find((target) => existsSync(path.join(root, target)));
  if (taken) return `${taken} already exists`;
  // The folder of a service can have another name, such as services/router-go for "router".
  const image = new RegExp(`^ *repository: paved-road/${name}$`, 'm');
  const owner = globSync('{services/*,workflows}/deploy/values.yaml', { cwd: root }).find((file) =>
    image.test(readFileSync(path.join(root, file), 'utf8')),
  );
  if (owner) return `${owner} already uses the name "${name}"`;
  return undefined;
}

const fill = (text) =>
  text
    .replaceAll('__name__', name)
    .replaceAll('__Name__', name[0].toUpperCase() + name.slice(1))
    .replaceAll('__NAME__', name.toUpperCase());

function create() {
  // Built aside and then moved, so a half-written service is never visible.
  const staging = mkdtempSync(path.join(root, '.new-service-'));
  const moved = [];
  try {
    cpSync(path.join(root, 'templates/service'), staging, { recursive: true });
    // Deepest first, so a folder is renamed after its content.
    for (const entry of readdirSync(staging, { recursive: true, withFileTypes: true }).reverse()) {
      const file = path.join(entry.parentPath, entry.name);
      if (entry.isFile()) writeFileSync(file, fill(readFileSync(file, 'utf8')));
      if (entry.name !== fill(entry.name)) renameSync(file, path.join(entry.parentPath, fill(entry.name)));
    }
    for (const target of targets) {
      renameSync(path.join(staging, target), path.join(root, target));
      moved.push(target);
    }
  } catch (error) {
    for (const target of moved) rmSync(path.join(root, target), { recursive: true });
    throw error;
  } finally {
    rmSync(staging, { recursive: true, force: true });
  }
}

// Ctrl+C waits until the files are complete, which takes milliseconds.
for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, () => {});

try {
  const reason = problem();
  if (reason) throw new Error(reason);
  create();
} catch (error) {
  console.error(`Cannot create the service: ${error.message}`);
  process.exit(1);
}
console.log(`Created ${targets.join(', ')}

Next:
  make test               run its tests with all the others
  make deploy name=${name}   build it and run it in dev
Then read docs/platform/new-service.md to make it yours.`);
