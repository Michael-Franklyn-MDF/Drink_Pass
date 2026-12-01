import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { createCardHandler } from '../functions/_shared/card-api.ts';

const database = process.env.DRINK_PASS_TEST_DATABASE_URL;
const script = fileURLToPath(new URL('../ops/provision.mjs', import.meta.url));

test('provision an isolated event, reuse credentials and rotate cards and devices explicitly', { skip: !database }, async () => {
  const url = new URL(database);
  const env = {
    ...process.env,
    PGHOST: url.hostname, PGPORT: url.port || '5432',
    PGDATABASE: decodeURIComponent(url.pathname.slice(1)),
    PGUSER: decodeURIComponent(url.username), PGPASSWORD: decodeURIComponent(url.password),
    PGSSLMODE: url.searchParams.get('sslmode') ?? 'prefer',
  };
  const query = (input) => execFileSync('psql', ['-XqAtw', '-v', 'ON_ERROR_STOP=1'], {
    input, encoding: 'utf8', env, stdio: ['pipe', 'pipe', 'pipe'],
  }).trim();
  const provision = (action, event, ...args) => execFileSync(process.execPath, [script, action, '--event', event, ...args], {
    encoding: 'utf8', env, stdio: ['ignore', 'pipe', 'pipe'],
  }).trim();
  const directory = mkdtempSync(join(tmpdir(), 'provision-test-'));
  const event = randomUUID();
  const otherEvent = randomUUID();
  const admin = randomUUID();
  const cards = join(directory, 'cards.json');
  const rerun = join(directory, 'cards-rerun.json');
  const replacement = join(directory, 'replacement.json');
  const phone = join(directory, 'phone.json');
  const newPhone = join(directory, 'new-phone.json');
  const deviceArgs = ['--label', 'Phone A', '--bartender', 'Test Bartender', '--bar', 'Bar 1',
    '--endpoint', 'http://127.0.0.1:54321/functions/v1/'];
  const read = (path) => JSON.parse(readFileSync(path, 'utf8'));

  try {
    query(`insert into drink_pass.events (id, name, event_date, default_vouchers) values
      ('${event}', 'Provision test', current_date, 5), ('${otherEvent}', 'Other event', current_date, 5);
      insert into drink_pass.card_events values ('${event}'), ('${otherEvent}');
      insert into drink_pass.guests (event_id, full_name, identifier, identifier_type, department, role, allowance, remaining)
      values ('${event}', 'Test Staff', 'STAFF1', 'Staff ID', 'Test', 'staff', 5, 5),
        ('${event}', 'Test Manager', 'MANAGER1', 'Staff ID', 'Test', 'manager', null, null),
        ('${otherEvent}', 'Other Staff', 'STAFF1', 'Staff ID', 'Test', 'staff', 5, 5);
      insert into auth.users (id, email) values ('${admin}', '${admin}@example.invalid');
      insert into drink_pass.operators (user_id, role, label) values ('${admin}', 'admin', 'Test Admin');`);
    assert.throws(() => provision('cards', event, '--staff-id', 'MISSING'), /No matching guest/);
    assert.equal(JSON.parse(provision('cards', event)).cards.length, 2);
    assert.equal(query(`select count(*) from drink_pass.cards where event_id = '${event}';`), '0');
    provision('cards', event, '--apply', '--output', cards);
    provision('cards', event, '--apply', '--output', rerun);
    const first = read(cards).cards.find(card => card.staffId === 'STAFF1');
    assert.equal(first.cardType, 'blue');
    assert.equal(read(cards).cards.find(card => card.staffId === 'MANAGER1').cardType, 'gold');
    assert.equal(read(rerun).cards.find(card => card.staffId === 'STAFF1').qr, first.qr);
    assert.equal(statSync(cards).mode & 0o777, 0o600);
    const [version, id, signature] = first.qr.split('.');
    assert.equal(id, first.cardId);
    const signatureHex = Buffer.from(signature, 'base64url').toString('hex');
    assert.equal(query(`select public.drink_pass_verify_qr('${version}.${id}', '${signatureHex}');`), 't');
    assert.equal(query(`select count(*) from drink_pass.cards where event_id = '${otherEvent}';`), '0');

    assert.equal(JSON.parse(provision('register-device', event, ...deviceArgs)).action, 'register');
    assert.equal(query(`select count(*) from drink_pass.devices where event_id = '${event}';`), '0');
    const registered = JSON.parse(provision('register-device', event, ...deviceArgs, '--credentials', phone, '--apply'));
    assert.equal(JSON.parse(provision('register-device', event, ...deviceArgs, '--credentials', phone, '--apply')).action, 'reuse');
    assert.equal(statSync(phone).mode & 0o777, 0o600);
    const credentials = read(phone);
    const hash = createHash('sha256').update(credentials.DRINK_PASS_DEVICE_KEY).digest('hex');
    assert.equal(query(`select key_hash from drink_pass.devices where id = '${registered.deviceId}';`), hash);
    const request = randomUUID();
    const handler = createCardHandler('redeem', async (signed, bytes) => {
      assert.equal(signed, `${version}.${id}`);
      assert.equal(Buffer.from(bytes).toString('hex'), signatureHex);
      return query(`select public.drink_pass_verify_qr('${version}.${id}', '${signatureHex}');`) === 't';
    }, async (keyHash) => {
      assert.equal(keyHash, hash);
      return query(`select public.drink_pass_card_device_is_active('${hash}');`) === 't';
    }, async (name, params) => {
      assert.equal(name, 'drink_pass_card_redeem');
      assert.deepEqual(params, { p_card: id, p_key_hash: hash, p_request: request });
      return JSON.parse(query(`select public.drink_pass_card_redeem('${hash}', '${id}', '${request}');`));
    });
    const redeem = () => handler(new Request('https://example.invalid/functions/v1/redeem', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-Drink-Pass-Device-Key': credentials.DRINK_PASS_DEVICE_KEY },
      body: JSON.stringify({ qr: first.qr, requestId: request }),
    }));
    const accepted = await (await redeem()).json();
    assert.equal(accepted.status, 'accepted');
    assert.equal(accepted.drinksLeft, 4);
    assert.deepEqual(await (await redeem()).json(), accepted);
    assert.equal(query(`select count(*) from drink_pass.redemptions where event_id = '${event}' and status = 'accepted';`), '1');
    const state = JSON.parse(query(`begin;
      set local "request.jwt.claim.sub" = '${admin}';
      select public.drink_pass_state('admin', null, '${event}');
      commit;`));
    assert.equal(state.orders.length, 1);
    assert.equal(state.orders[0].guest.staffId, 'STAFF1');
    assert.equal(state.orders[0].bartender, 'Test Bartender');
    assert.equal(state.guests.find(guest => guest.identifier === 'STAFF1').remaining, 4);

    provision('cards', event, '--staff-id', 'STAFF1', '--replace-card', id, '--apply', '--output', replacement);
    assert.notEqual(read(replacement).cards[0].cardId, id);
    assert.equal(query(`select status from drink_pass.cards where id = '${id}';`), 'replaced');
    assert.throws(() => provision('revoke-device', otherEvent, '--device', registered.deviceId, '--apply'), /not found in this event/);
    const replaced = JSON.parse(provision('replace-device', event, '--device', registered.deviceId,
      ...deviceArgs, '--credentials', newPhone, '--apply'));
    assert.equal(query(`select active from drink_pass.devices where id = '${registered.deviceId}';`), 'f');
    assert.equal(query(`select active from drink_pass.devices where id = '${replaced.deviceId}';`), 't');
    provision('revoke-device', event, '--device', replaced.deviceId, '--apply');
    assert.equal(query(`select active from drink_pass.devices where id = '${replaced.deviceId}';`), 'f');
  } finally {
    try {
      const events = `('${event}', '${otherEvent}')`;
      query(`begin;
        delete from drink_pass.redemptions where event_id in ${events};
        delete from drink_pass.cards where event_id in ${events};
        delete from drink_pass.devices where event_id in ${events};
        delete from drink_pass.guests where event_id in ${events};
        delete from drink_pass.card_events where event_id in ${events};
        delete from drink_pass.events where id in ${events};
        delete from auth.users where id = '${admin}';
        commit;`);
    } finally {
      rmSync(directory, { recursive: true, force: true });
    }
  }
});
