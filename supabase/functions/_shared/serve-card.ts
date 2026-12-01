import { createCardHandler } from './card-api.ts';

export function serveCard(action: 'lookup' | 'redeem') {
  const url = Deno.env.get('SUPABASE_URL');
  const keys = Deno.env.get('SUPABASE_SECRET_KEYS');
  const secret = keys ? JSON.parse(keys).default : undefined;
  const legacyKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const serviceKey: string | undefined = secret ?? legacyKey;
  if (!url || !serviceKey) throw new Error('Supabase backend configuration is missing.');

  const headers = new Headers({ apikey: serviceKey, 'Content-Type': 'application/json' });
  if (!secret) headers.set('Authorization', 'Bearer ' + serviceKey);

  async function rpc(name: string, params: Record<string, string | null>) {
    const response = await fetch(new URL('/rest/v1/rpc/' + name, url), {
      method: 'POST',
      headers,
      body: JSON.stringify(params),
      signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) throw new Error('Card database request failed.');
    return await response.json();
  }
  const verifier = Deno.env.get('DRINK_PASS_QR_SECRET') || (async (signed: string, signature: Uint8Array) => {
    const hex = Array.from(signature, (byte) => byte.toString(16).padStart(2, '0')).join('');
    return await rpc('drink_pass_verify_qr', { p_signed: signed, p_signature: hex }) === true;
  });
  const handler = createCardHandler(action, verifier, async (p_key_hash) =>
    await rpc('drink_pass_card_device_is_active', { p_key_hash }) === true, rpc);
  Deno.serve(handler);
}
