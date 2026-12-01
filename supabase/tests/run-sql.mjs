// Runs the SQL tests in supabase/tests against an in-memory PostgreSQL (PGlite).
// Each test file gets a fresh database with all migrations applied, plus minimal
// stand-ins for the Supabase pieces the migrations rely on (auth, vault, roles).
// Usage: npm run test:sql [-- file.sql ...]
import { readdir, readFile } from 'node:fs/promises';
import { basename, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';

const root = fileURLToPath(new URL('..', import.meta.url));
const migrationsDir = join(root, 'migrations');
const testsDir = join(root, 'tests');

// Test-only stand-ins. The signing key is a fixed dummy, never a real secret.
const supabaseStubs = `
  create schema extensions;
  create extension pgcrypto with schema extensions;
  create role anon nologin;
  create role authenticated nologin;
  create role service_role nologin;

  create schema auth;
  create table auth.users (id uuid primary key, email text);
  create function auth.uid() returns uuid language sql stable as
    $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  grant usage on schema auth to anon, authenticated, service_role;

  create schema vault;
  create table vault.decrypted_secrets (name text primary key, decrypted_secret text not null);
  insert into vault.decrypted_secrets values ('drink_pass_qr_signing_key', repeat('0123456789abcdef', 4));
`;

async function freshDatabase(migrations) {
  const db = await PGlite.create({ extensions: { pgcrypto } });
  await db.exec(supabaseStubs);
  for (const file of migrations) {
    try {
      await db.exec(await readFile(join(migrationsDir, file), 'utf8'));
    } catch (error) {
      throw new Error(`Migration ${file} failed: ${error.message}`);
    }
  }
  return db;
}

const migrations = (await readdir(migrationsDir)).filter((f) => f.endsWith('.sql')).sort();
const requested = process.argv.slice(2).map((f) => basename(f));
const tests = (await readdir(testsDir))
  .filter((f) => f.endsWith('.sql') && (requested.length === 0 || requested.includes(f)))
  .sort();

if (tests.length === 0) {
  console.error('No SQL tests matched.');
  process.exit(1);
}

let failed = 0;
for (const test of tests) {
  const started = Date.now();
  let db;
  try {
    db = await freshDatabase(migrations);
    await db.exec(await readFile(join(testsDir, test), 'utf8'));
    console.log(`✔ ${test} (${Date.now() - started} ms)`);
  } catch (error) {
    failed += 1;
    console.log(`✘ ${test}\n  ${error.message}`);
  } finally {
    await db?.close();
  }
}

console.log(`\n${tests.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
