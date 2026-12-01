import { spawnSync } from 'node:child_process';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { constants } from 'node:fs';
import { lstat, open, readFile } from 'node:fs/promises';
import { parseArgs } from 'node:util';

const usage = `Usage: node supabase/ops/provision.mjs <cards|register-device|replace-device|revoke-device> --event UUID [--apply]
  cards [--staff-id ID] [--replace-card UUID] [--output PATH]
  register-device --label LABEL --bartender NAME --bar BAR --endpoint URL [--credentials PATH]
  replace-device --device UUID --label LABEL --bartender NAME --bar BAR --endpoint URL [--credentials PATH]
  revoke-device --device UUID
Uses libpq connection settings. Dry run is the default. See supabase/ops/README.md.
Device commands accept --print-sql to print the SQL for the Supabase SQL Editor instead of running psql.`;

const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const keyPattern = /^[A-Za-z0-9_-]{43}$/;
const optionsByAction = {
  cards: ['staff-id', 'replace-card', 'output'],
  'register-device': ['label', 'bartender', 'bar', 'endpoint', 'credentials'],
  'replace-device': ['device', 'label', 'bartender', 'bar', 'endpoint', 'credentials'],
  'revoke-device': ['device'],
};

function requireId(value, option) {
  if (!uuid.test(value ?? '')) throw new Error(`Provide a UUID with --${option}.`);
  return value.toLowerCase();
}

async function writeProtected(path, value) {
  const file = await open(path, 'wx', 0o600);
  try {
    await file.writeFile(JSON.stringify(value, null, 2) + '\n');
    await file.sync();
  } finally {
    await file.close();
  }
}

async function readCredentials(path) {
  if (!path) return null;
  let file;
  try {
    file = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
    const stat = await file.stat();
    if (!stat.isFile() || stat.uid !== process.getuid() || (stat.mode & 0o077) !== 0) {
      throw new Error('The credential file must be a private regular file owned by this user.');
    }
    return JSON.parse(await file.readFile('utf8'));
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    if (error instanceof SyntaxError) throw new Error('The credential file is not valid JSON.');
    throw error;
  } finally {
    await file?.close();
  }
}

function endpointFrom(value) {
  let endpoint;
  try {
    endpoint = new URL(value);
  } catch {
    throw new Error('Provide an Edge Functions URL ending in /functions/v1/ with --endpoint.');
  }
  const local = ['localhost', '127.0.0.1', '[::1]'].includes(endpoint.hostname);
  if ((endpoint.protocol !== 'https:' && !(local && endpoint.protocol === 'http:')) ||
      endpoint.username || endpoint.password || endpoint.search || endpoint.hash ||
      endpoint.pathname !== '/functions/v1/') {
    throw new Error('Provide an HTTPS Edge Functions URL ending in /functions/v1/ with --endpoint.');
  }
  return endpoint.href;
}

async function main() {
  const [action, ...args] = process.argv.slice(2);
  if (!action || ['--help', '-h'].includes(action)) {
    console.log(usage);
    return;
  }
  if (!Object.hasOwn(optionsByAction, action)) throw new Error('Choose a provisioning command from --help.');
  const { values } = parseArgs({ args, options: {
    apply: { type: 'boolean', default: false }, event: { type: 'string' },
    'print-sql': { type: 'boolean', default: false },
    ...Object.fromEntries(optionsByAction[action].map(option => [option, { type: 'string' }])),
  } });
  const event = requireId(values.event, 'event');
  const input = { action, event, apply: values.apply };
  const printSql = values['print-sql'];
  if (printSql && action === 'cards') {
    throw new Error('--print-sql is for device commands. Use Download all QR codes in Admin for cards.');
  }
  const sql = await readFile(new URL('./provision.sql', import.meta.url), 'utf8');

  function run(apply = input.apply) {
    // Base64 embeds parameter data in a SQL literal without injecting SQL syntax.
    const data = Buffer.from(JSON.stringify({ ...input, apply })).toString('base64');
    const query = `begin;\n${sql}\nselect pg_temp.provision(convert_from(decode('${data}', 'base64'), 'UTF8')::jsonb);\ncommit;\n`;
    // The SQL carries only the key's SHA-256 hash, never the device key.
    if (printSql) {
      // The SQL Editor can reuse a session, so drop a helper left by an earlier paste.
      process.stdout.write(query.replace('begin;\n', 'begin;\ndrop function if exists pg_temp.provision(jsonb);\n'));
      return null;
    }
    const result = spawnSync('psql', ['-XqAtw', '-v', 'ON_ERROR_STOP=1'], {
      input: query, encoding: 'utf8', maxBuffer: 16 * 1024 * 1024,
      env: { ...process.env, PGCONNECT_TIMEOUT: process.env.PGCONNECT_TIMEOUT || '8' },
    });
    if (result.error?.code === 'ENOENT') throw new Error('Install psql and add it to PATH.');
    if (result.error || result.status !== 0) {
      const detail = result.stderr?.match(/^ERROR:\s+Drink Pass: ([^\r\n]*)/m)?.[1];
      throw new Error(detail ?? 'Database provisioning failed. Check the connection, migration state and signing configuration.');
    }
    return JSON.parse(result.stdout.trim());
  }

  if (action === 'cards') {
    input.staffId = values['staff-id']?.trim();
    if (values['staff-id'] && !input.staffId) throw new Error('Provide a non-blank Staff ID.');
    if (values['replace-card']) {
      input.replace = requireId(values['replace-card'], 'replace-card');
      if (!input.staffId) throw new Error('Provide --staff-id when replacing a card.');
    }
    if (input.apply) {
      if (!values.output) throw new Error('Choose a new protected --output file for signed cards.');
      const exists = await lstat(values.output).catch(error => {
        if (error.code !== 'ENOENT') throw error;
        return null;
      });
      if (exists) throw new Error('The card output file already exists. Choose a new path.');
      const result = run();
      await writeProtected(values.output, result);
      console.log(`Stored signed QR data for ${result.cards.length} card(s).`);
    } else {
      console.log(JSON.stringify(run(), null, 2));
    }
    return;
  }

  if (action === 'revoke-device') {
    input.id = requireId(values.device, 'device');
    const result = run();
    if (result) console.log(JSON.stringify(result, null, 2));
    return;
  }

  for (const field of ['label', 'bartender', 'bar']) {
    input[field] = values[field]?.trim();
    if (!input[field]) throw new Error(`Provide a non-blank --${field}.`);
  }
  if (action === 'replace-device') input.replace = requireId(values.device, 'device');
  const endpoint = endpointFrom(values.endpoint);
  if (input.apply && !values.credentials) throw new Error('Choose a protected --credentials file for the device.');
  const existing = await readCredentials(values.credentials);
  const credentials = existing ?? {
    DRINK_PASS_ENDPOINT: endpoint,
    DRINK_PASS_DEVICE_KEY: randomBytes(32).toString('base64url'),
    DRINK_PASS_EVENT_ID: event,
    DRINK_PASS_DEVICE_ID: randomUUID(),
    DRINK_PASS_REPLACES_DEVICE_ID: input.replace ?? '',
  };
  if (!credentials || typeof credentials !== 'object' ||
      credentials.DRINK_PASS_EVENT_ID !== event || credentials.DRINK_PASS_ENDPOINT !== endpoint ||
      credentials.DRINK_PASS_REPLACES_DEVICE_ID !== (input.replace ?? '') ||
      !keyPattern.test(credentials.DRINK_PASS_DEVICE_KEY ?? '') || !uuid.test(credentials.DRINK_PASS_DEVICE_ID ?? '')) {
    throw new Error('The credential file does not match this event, endpoint or replacement command.');
  }
  input.id = credentials.DRINK_PASS_DEVICE_ID;
  input.hash = createHash('sha256').update(credentials.DRINK_PASS_DEVICE_KEY).digest('hex');
  if (input.apply && !existing) {
    if (!printSql) run(false);
    // Persist the key before committing a hash so a rerun can recover an interrupted registration.
    await writeProtected(values.credentials, credentials);
  }
  const result = run();
  if (result) console.log(JSON.stringify(result, null, 2));
}

main().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
