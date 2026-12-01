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

If a live scan cannot reach the service, keep scanning and check **Scan queue**
for saved cards. The app retries on launch, on resume, and every five minutes
while open. **Sync now** retries immediately. When a card is ready, select
**Verify guest**, check who is present, tap **Confirm drink**, and wait for the green
**Drink recorded** toast before serving. Dismiss scans for guests who have left.

If a confirmation was interrupted, use **Recover confirmation** to check the
original result. Check whether the drink was already handed over before serving
from a recovered result. Scanning can continue while a confirmation is pending.
