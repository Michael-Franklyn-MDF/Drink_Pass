# Drink Pass bartender

The app runs with a demo backend by default. Scan a card, check the guest's
name and staff ID, then tap **Confirm drink** once. Demo counts are stored only in memory.

From this directory, run:

```sh
flutter pub get
flutter test
flutter run
```

Tap **Use sample card** to try the flow without a camera. To test the camera,
scan a QR containing `drink-pass-demo-staff` or `drink-pass-demo-manager`.
An unrelated QR should show the refusal screen.

For a live install and first-scan verification, use the [event provisioning runbook](../supabase/ops/README.md).

If a live scan cannot reach the service, keep scanning and check **Waiting guests**
for saved cards. The app retries on launch, on resume, and every 30 seconds
while open. **Check now** retries immediately. When a card is ready, select
**Verify**, check who is present, tap **Confirm drink**, and wait for the green
**Drink recorded** toast before serving. **Remove** scans for guests who have left.

If a confirmation was interrupted, use **Check last drink** to check the
original result. Check whether the drink was already handed over before serving
from a recovered result. Scanning can continue while a confirmation is pending.

## Analytics (PostHog)

The app sends a few events to PostHog when its build includes a project
token. Without one (demo builds, tests) nothing is sent. Events never include
guest names, Staff IDs or QR contents; every event carries the
`drink_pass_event_id` and `drink_pass_device_id` from the phone's defines file
and `live` (false for demo builds).

To switch it on, add these to the phone's private defines file before
building:

```json
"DRINK_PASS_POSTHOG_KEY": "phc_…",
"DRINK_PASS_POSTHOG_HOST": "https://us.i.posthog.com"
```

The host defaults to the US cloud; use `https://eu.i.posthog.com` for an EU
project. Events are queued on the phone and sent when it has a connection.

| Event | When | Properties |
| --- | --- | --- |
| `card_checked` | A scanned card was looked up | `result` (ok, refused, offline), `reason`, `duration_ms`, `guest_type`, `drinks_left` |
| `card_check_cancelled` | The bartender cancelled a slow lookup | none |
| `scan_saved_for_sync` | A scan went into the offline queue | `reason` (offline, confirmation_pending, already_queued), `queue_size` |
| `queue_synced` | A queue sync finished | `result` (ok, failed), `reason`, `scans`, `duration_ms` |
| `queued_scan_dismissed` | A queued scan was dismissed | `queue_size` |
| `drink_confirmed` | A drink was recorded | `duration_ms`, `verify_ms` (time on the Verify screen), `from_queue` |
| `drink_confirm_failed` | Confirm drink was refused or failed | `reason`, `retryable`, `duration_ms` |
| `confirmation_recovered` | Check last drink finished | `result` (ok, failed), `reason` |
| `camera_failed` | The camera could not start | `error` |

PostHog also records app open and close. Session replay, surveys and feature
flags are off.
