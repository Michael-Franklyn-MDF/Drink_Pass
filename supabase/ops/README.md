# Provision a physical-card event

Use Node 24, `psql` and a PostgreSQL operator account that can manage the private `drink_pass` schema and execute its Vault-backed signing function. Select the intended database through a libpq service profile or standard `PG*` settings. Store connection credentials outside the checkout, such as in a protected passfile. Confirm the database target before any `--apply` command.

## Issue cards

Admin automatically issues a card when you import or add a guest to a physical-card event. Open **Manage QR** in the guest list to download the current code, generate a code for a guest imported before this feature, or replace a lost card. Replacement invalidates the previous code and preserves the guest’s allowance and order history. For printing, **Download all QR codes** on the guest list creates a ZIP with one PNG per guest and `cards.csv` (Staff ID, name, department, guest type, card colour, image file name and QR text) for data merge in a design tool. It issues cards for guests who have none, never changes existing cards, and lists skipped guests in `skipped-guests.csv`. Treat the ZIP as a set of drink passes. For command-line provisioning and batch exports, follow the steps below.

1. In live desktop Admin, create the physical-card event, import guests and copy its event UUID from the Admin URL. Confirm the Orders view starts at zero. Apply the repository migrations and make sure Vault contains `drink_pass_qr_signing_key` for this environment. If an Edge deployment uses `DRINK_PASS_QR_SECRET`, it must use the same signing key as Vault. Keep that key server-side and stable for the lifetime of issued cards.
2. Validate the guest list and see which cards would be issued or reused. The command refuses missing or ambiguous Staff IDs. Add `--staff-id` to select one guest.

   ```sh
   node supabase/ops/provision.mjs cards --event "$EVENT_ID"
   ```

3. Create a private directory outside the checkout. Apply the operation and write the signed QR data to a new file inside it. Both the QR data and any prints should be handled as physical passes. Encode each card's `qr` field as the literal QR content using a local QR generator, and match the printed card to its `staffId`. Blue cards are for staff and gold cards are for managers.

   ```sh
   node supabase/ops/provision.mjs cards --event "$EVENT_ID" --apply \
     --output "$PRIVATE_DIR/cards.json"
   ```

   Rerunning into a new output file reuses the active cards and reproduces their QR values. To replace a lost card, first run `cards` as a dry run to find its active card ID. Then use `cards --staff-id "$STAFF_ID" --replace-card "$OLD_CARD_ID"` to preview the replacement and add `--apply --output "$PRIVATE_DIR/replacement.json"` to confirm. This voids the previous card and keeps the guest's allowance and cooldown history. If the replacement succeeded but the output could not be written, use `cards --staff-id "$STAFF_ID"` and export the current card into a new file.

## Register a bartender phone

Use one distinct label per active device at the event. Run the command without `--apply` first. Add `--apply` to create a private Flutter defines file and register its key hash in the event. Keep each file with its corresponding phone. The command can be retried with the same file even if the first run interrupted database registration.

Without `psql`, add `--print-sql` to `register-device`, `replace-device` or `revoke-device`. The command still writes the credentials file, then prints the SQL (it contains only the key hash) to run in the Supabase SQL Editor. Running it again with the same file reuses the registration.

```sh
node supabase/ops/provision.mjs register-device --event "$EVENT_ID" \
  --label 'Phone 1' --bartender 'Bartender name' --bar 'Bar 1' \
  --endpoint "$EDGE_FUNCTIONS_URL" --credentials "$PRIVATE_DIR/phone-1.json" --apply
```

The endpoint must end in `/functions/v1/`. From `bartender/`, build for the intended phone with the protected `--dart-define-from-file` argument. Use `flutter build apk` for Android or `flutter build ios` for iOS with appropriate signing. For a connected test phone, use `flutter run --dart-define-from-file="$PRIVATE_DIR/phone-1.json"`. The built app contains that phone's credential. Limit distribution to the intended phone and keep the defines file and build out of source control.

To revoke a lost phone, run `revoke-device --event "$EVENT_ID" --device "$DEVICE_ID"`, review the dry run, then add `--apply`. To exchange an active registered phone, use `replace-device --device "$DEVICE_ID"` with the same registration parameters and a new credential file. This atomically deactivates the old registration and creates a new one. Use `register-device` if the old phone is already revoked. The tool uses the original device ID for retries and refuses to reuse revoked credentials.

## Verify on a disposable event before rollout

- Run `npm run test:sql`. It applies every migration to a throwaway in-memory database and runs the SQL tests in `supabase/tests` without touching any Supabase project.
- Deploy the migration before the matching Edge Functions. Run the two-connection SQL check using a disposable database, then run the web and Flutter suites.
- Install the live build on a phone. Scan an issued card, confirm once, and compare the guest, bartender, timestamp and new allowance in desktop Admin. Check that a second phone or an incorrect event cannot create an extra accepted row during the cooldown or across events.
- Use a separate test guest for recovery. Interrupt a confirmation after the server records it and before acknowledging it in the app. Relaunch, tap **Recover confirmation**, verify the timestamp and check Admin still shows one drink for that attempt. Acknowledge the result before starting a new scan.
- Recover unresolved confirmations before routine device replacement. If a device is already inactive or configured differently, have the technical operator reconcile the original event and device against Admin before resuming service. Restore the original registration only if its credential is still trusted. Preserve app data while investigating.
