# Drink Pass

Staff drink voucher system: desktop Admin (Vite + React), Flutter bartender app
([bartender/](bartender/README.md)) and a Supabase backend
([provisioning runbook](supabase/ops/README.md)).

Running a real event? Follow [LIVE-EVENT-SETUP.md](LIVE-EVENT-SETUP.md).

## Environments

| File | Supabase project | Used by |
| --- | --- | --- |
| `.env.local` (not committed) | Development | `npm run dev`, `npm run build` |
| `.env.live` (committed, publishable key only) | Live (`lctfynyqmiaazvdwgjxi`) | `npm run build:live`, `npm run deploy:live` |

Never put a secret or service-role key in either file.

## Checks

```sh
DRINK_PASS_BROWSER_CHANNEL=chrome npm test
npm run build
node --test supabase/tests/card_edge.test.mjs
(cd bartender && flutter test --no-pub)
```

## Deploy the hosted Admin

The Admin is served by the Cloudflare Worker `drink-pass-live` as static assets
(`wrangler.json`). It is reached at `https://drink-pass-live.drink-pass.workers.dev/admin`.

1. Start from a clean, committed working tree and run the checks above.
2. Confirm the Cloudflare account: `npx wrangler whoami`.
3. Build for Live and check the output without uploading:
   ```sh
   npm run build:live
   npx wrangler deploy --dry-run
   ```
4. Deploy: `npm run deploy:live`. Note the version ID it prints.

`build:live` uses the default production mode, so the same commit produces the
same asset names. To check what is live, compare the `assets/index-*.js` name
served by `/admin` with the one in `dist/assets/`.

Deploy database migrations before the matching Edge Functions (see the
provisioning runbook).
