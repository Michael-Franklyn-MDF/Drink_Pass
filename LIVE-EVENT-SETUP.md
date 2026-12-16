# Setting up a live Drink Pass event

This is the step-by-step checklist for running Drink Pass at a real event: from the final guest list to closing the event afterwards. Work through it in order. Each section ends with a check, so you know it worked before moving on.

> **Use a new event for the real guests.** "Hosted Phone Rehearsal (Test Only)" holds test guests, test cards and test drinks. Never import the real roster into it.

## At a glance

| When | What | Section |
| --- | --- | --- |
| 2–3 weeks before | Settle the open decisions and collect the guest list | [1](#1-settle-the-decisions-first), [2](#2-prepare-the-guest-list) |
| 1–2 weeks before | Create the event, import guests, print cards | [3](#3-create-the-event-in-admin), [4](#4-import-the-guests), [5](#5-print-the-cards) |
| 1 week before | Register and install each bar phone | [6](#6-set-up-each-bar-phone) |
| 1–3 days before | Rehearse at the venue on its network | [7](#7-rehearse-at-the-venue) |
| Event day | Brief bartenders, watch Admin | [8](#8-on-the-day) |
| After the event | Export orders, switch phones off, tidy up secrets | [9](#9-after-the-event) |

## Where things are

| Thing | Where |
| --- | --- |
| Admin | <https://drink-pass-live.drink-pass.workers.dev/admin> (use a desktop or laptop) |
| Live database | Supabase project `lctfynyqmiaazvdwgjxi` → **SQL Editor** |
| Phone endpoint | `https://lctfynyqmiaazvdwgjxi.supabase.co/functions/v1/` |
| Private files | `~/DrinkPass-private/` on the Mac: phone keys and card downloads. Only you can read it. Never commit or share it. |
| Detailed operator notes | [supabase/ops/README.md](supabase/ops/README.md) |

## 1. Settle the decisions first

Decide these before building anything. Some change what gets imported or printed.

- [ ] **Manager drinks.** Managers currently have **no drink limit** (the app shows "No drink limit"). Confirm that is the policy.
- [ ] **Staff allowance.** New events give staff **5 drinks**. Any guest can have a different number through the **Drink allowance** column (section 2).
- [ ] **Cooldown.** Each guest must wait **5 minutes** between drinks, across all bars. Confirm that suits the event.
- [ ] **Payment report.** Decide which fields the final settlement report needs. Today's export includes Staff ID and separates staff and manager details.
- [ ] **Bars and phones.** How many bars, which phone at each bar, and which bartender. Each phone needs its own registration (section 6). Bring one spare.
- [ ] **Admin operators.** Who runs Admin on the day. Each person should have their own named login, not a shared password.
- [ ] **Venue network.** Venue Wi-Fi or mobile data for each phone, and who can fix the Wi-Fi on the day.

**Check:** every box above has an answer written down.

## 2. Prepare the guest list

1. In Admin, open **Guests → Import** and use **Download a template**. Choose **Excel** if you can: it has a Guest type dropdown, fills in the allowance for you, and keeps leading zeros in Staff IDs. Its **How to fill** sheet repeats the rules below.
2. Fill in one row per guest:

   | Column | What to enter |
   | --- | --- |
   | Full name | As it should appear to the bartender |
   | Staff ID | Must be **unique** within the event. Leading zeros are kept in CSV files. |
   | Department | Shown on the guest card |
   | Guest type | Excel: pick **Staff** or **Manager** from the dropdown. CSV: type `staff` or `manager` (blank means staff). |
   | Drink allowance | Excel fills this in: the event default (5) for Staff, **Uncapped** for Manager. Type a different number to change one staff guest. In CSV, leave it blank for the default. Managers are always uncapped. |

3. Before importing:
   - [ ] No duplicate or blank Staff IDs.
   - [ ] Guest type is only `staff` or `manager`.
   - [ ] If you pasted Staff IDs into Excel from elsewhere, check that leading zeros survived. The template's Staff ID column is formatted as text, but pasting can override that.

**Check:** the row count matches the number of invited guests.

## 3. Create the event in Admin

1. Sign in to Admin with your named login.
2. In the **Event** picker, choose **+ New event**.
3. Enter the **Event name** and **Event date**, then **Create event**. Every new event uses physical cards automatically.
4. Admin switches to the new event. The browser address now ends in `?event=…`. That long ID is the **event ID**. Copy it into your notes, because section 6 needs it.

**Check:**
- [ ] The event picker shows the new event, not the rehearsal.
- [ ] **Orders** is empty: zero drinks served.

## 4. Import the guests

1. With the new event selected, open **Guests → Import** and upload the file from section 2.
2. If any row is invalid, Admin stops and imports **nothing**, with a message such as "Check guest details on row 12". Fix that row in the file and import again.
3. On success it reports "N imported. M duplicates skipped." Guests already in the event are skipped, so re-importing is safe: existing guests and their cards are kept.
4. For one or two late additions, use **Add guest** instead.

Every imported guest gets a signed QR card automatically. Staff cards are **blue**; manager cards are **gold**.

**Check:**
- [ ] The guest count in Admin matches your list.
- [ ] Spot-check 3–4 guests: name, Staff ID, guest type and drinks left are right.

## 5. Print the cards

1. In **Guests**, choose **Download all QR codes**, then **Download ZIP**. Save it in `~/DrinkPass-private/`.
2. The ZIP contains:
   - one PNG QR image per guest
   - `cards.csv`: Staff ID, name, department, guest type, card colour, image file name and QR text. Use it for data merge in a design tool such as Canva or InDesign, so each printed card gets its own QR image.
   - `skipped-guests.csv`, only if some guests could not get a card. It says why, for example "Needs a unique Staff ID". Fix those guests in Admin and download again.
3. Print blue cards for staff and gold cards for managers. Use the **Card colour** column to sort them.
4. Downloading again later gives the **same** QR codes. It never invalidates printed cards.

> **Treat the ZIP and printed cards like cash.** Anyone holding a card's QR can claim that guest's drinks. Don't email the ZIP around. Delete spare copies after printing.

**Check:**
- [ ] Every guest has exactly one printed card, in the right colour.
- [ ] Scan 5–10 printed cards with a registered phone (section 6). Each should show the right guest. Tap **Cancel**, **not** Confirm drink.

**Lost or damaged card:** in Admin open the guest → **Manage QR** → **Regenerate QR**. The old card stops working straight away, and the guest keeps their remaining drinks and order history. Print the new QR from **Download QR**.

## 6. Set up each bar phone

Each phone gets its own key, built into the app installed on that phone. Repeat this section for every phone, using a different **label** each time ("Bar 1 phone", "Bar 2 phone", "Spare").

### 6a. Register the phone

On the Mac, from the `Drink Pass` folder, replace the values in capitals:

```sh
node supabase/ops/provision.mjs register-device --event EVENT_ID \
  --label 'Bar 1 phone' --bartender 'BARTENDER NAME' --bar 'Bar 1' \
  --endpoint https://lctfynyqmiaazvdwgjxi.supabase.co/functions/v1/ \
  --credentials ~/DrinkPass-private/bar-1-phone.json \
  --apply --print-sql | pbcopy
```

This does two things:

- It writes the phone's secret key to `~/DrinkPass-private/bar-1-phone.json`, readable only by you.
- It copies the registration SQL to the clipboard. The SQL contains only a fingerprint (hash) of the key, never the key itself.

Then, in Supabase **SQL Editor**, paste and **Run**. The result should say `"action": "register"`.

If you run the same command again with the same file, it reuses that registration (`"action": "reuse"`). It never creates a duplicate.

### 6b. Build and install the app

Connect the phone by USB, with USB debugging on. From the `bartender` folder:

```sh
flutter run --release -d DEVICE_ID --dart-define-from-file="$HOME/DrinkPass-private/bar-1-phone.json"
```

`flutter devices` lists the device IDs. This installs "Drink Pass Bartender" with that phone's key built in. If the phone already has a Drink Pass Bartender build (such as the demo), this replaces it.

> The installed app contains the phone's key. Install it only on the phone it was registered for. Don't share the built APK.

### 6c. Check the phone

1. Open the app. Allow camera access when asked. The camera view appears, with a grey **Connection not checked yet** strip at the top.
2. Scan a real guest card. It should show the guest's name and card colour, and the strip should turn green: **Online**.
3. Tap **Cancel**. Don't confirm a drink on a real guest.

| You see | Meaning |
| --- | --- |
| **Online** + the guest's name | Working |
| **This phone isn't registered** | The SQL from 6a wasn't run, or the app was built with a different file. Re-run 6a's SQL, or rebuild with the right file. |
| **Offline** | No network on the phone. Check Wi-Fi or mobile data. |
| **Camera unavailable** | Camera permission is off. Allow it in Android Settings → Apps, then tap **Try again**. |

> **iPhones** have not been tested yet. If one will be used, test signing, installation, camera permission, the offline queue and the launch screen on it well before the event.

### Replacing or switching off a phone

- **Lost or stolen phone:** switch it off immediately, and the phone can no longer record drinks:

  ```sh
  node supabase/ops/provision.mjs revoke-device --event EVENT_ID --device DEVICE_ID --apply --print-sql | pbcopy
  ```

  Paste and run the copied SQL in the SQL Editor. The device ID is `DRINK_PASS_DEVICE_ID` in that phone's file in `~/DrinkPass-private/`.
- **Swap a working phone for another:** use `replace-device --device OLD_DEVICE_ID` with the same options as 6a and a **new** credentials file. Then build the new phone with the new file. The old phone stops working when the SQL runs.

**Check:** every bar phone, plus the spare, shows **Online** and the right guest for a test card.

## 7. Rehearse at the venue

Do this on the venue's real network, with the real phones and some printed cards.

The event phones are registered to the **real** event. They can look up its cards, but don't confirm drinks on them, so the real event stays at zero orders. For the tests that confirm a drink, use phones registered to the rehearsal event, **Hosted Phone Rehearsal (Test Only)** (`e1f0699b-508e-48bd-bb1e-87e2e392b318`), with its test cards:

- the Samsung's **Drink Pass Rehearsal** app, which is already set up, and
- for the two-phone test, one more phone registered to the rehearsal event with 6a and 6b, using the rehearsal event ID and a label such as `Rehearsal phone 2`. Afterwards, revoke it and set that phone up for the real event: installing the real build replaces the rehearsal one.

**On the event phones (lookups only):**

- [ ] **Camera:** printed cards scan quickly under the bar's actual lighting. Tap **Cancel** each time.
- [ ] **Network:** every phone shows **Online** at its bar position.
- [ ] **Offline queue:**
  1. Turn off Wi-Fi and data, then scan a card. The strip shows **Offline · 1 not checked**.
  2. Turn the network back on and leave the app open without tapping anything. Within 30 seconds it should retry by itself, and the strip should show **Online · 1 waiting**.
  3. Tap the strip: the guest's name shows with a **Verify** button. Tap **Remove**. Don't confirm.

**On the rehearsal phones (confirms test drinks):**

- [ ] **Cooldown across bars:** confirm a drink for a test guest on one phone. Scan the same card on the second phone straight away: it must say **Don't serve — Last drink was less than 5 minutes ago.** Admin (rehearsal event) shows one drink.
- [ ] **Recovery:** start a confirmation and close the app before the result appears. Reopen it and tap **Check last drink**. It shows whether the drink was recorded. Admin shows only one drink.

**Both:**

- [ ] **Longer outage:** agree what bartenders do if the network is down for a long time. Do they keep scanning and serve later, or wait? Write it into the bartender card in section 8.
- [ ] **Battery:** each phone lasts the event, or has a charger at the bar.

**Check:** every box ticked, and the real event's **Orders** is still empty.

## 8. On the day

### Before doors open

- [ ] Phones charged, app open, strip **Online** at each bar.
- [ ] Real event selected in Admin, and **Orders** at zero.
- [ ] Bartenders briefed with the card below. Print it and keep it at each bar.
- [ ] Spare phone set up, and a pen and paper for anything unusual.

### Bartender card

> 1. **Scan** the guest's card inside the frame.
> 2. **Check the person** matches the name (and Staff ID if needed).
> 3. Tap **Confirm drink**.
> 4. **Green "Drink recorded"** → serve the drink. The camera is ready for the next card.
> 5. **Red "Don't serve"** → **do not serve.** The screen says why (no drinks left, last drink less than 5 minutes ago, card not valid).
> 6. **Amber "Not checked yet"** → do not serve yet. Tap **Try again**, or **Scan next** to move on.
>
> **Strip says Offline:** keep scanning. Cards are saved as "not checked yet". When it says Online again, tap **Waiting guests** → **Verify** → **Confirm drink** for each. **Never serve from a saved scan alone.** Wait for green.
>
> **"Last drink not confirmed" appears:** tap **Check last drink** before anything else. If it shows green, check whether that guest already got their drink before serving.
>
> **Card not recognised or lost:** send the guest to the Admin desk.

### At the Admin desk

- **Watch the Overview** (Admin opens on it). It updates by itself every few seconds: drinks served, guests served, staff drinks left, drinks per hour and per bartender, and the latest drinks. Open **Orders** for the full list.
- **Walk-in guest:** **Guests → Add guest**, then **Manage QR → Download QR** and print or show it.
- **Lost card:** **Manage QR → Regenerate QR**, then hand over the new code. The old card stops working.
- **Lost phone:** switch it off (section 6, "Replacing or switching off a phone") and move that bar to the spare.

## 9. After the event

1. **Export the results:** in **Orders**, use **Export spreadsheet** (and **Export PDF** if needed) for the agreed payment report. Save copies somewhere safe.
2. **Switch off every phone** with `revoke-device` (section 6). Run the printed SQL for each phone.
3. **Uninstall** Drink Pass Bartender from the event phones.
4. **Tidy up secrets:**
   - Delete the card ZIP and any print files from `~/DrinkPass-private/` (and from design tools or print shops), unless you must keep them.
   - Delete the phone key files once their phones are revoked.
   - Destroy leftover printed cards.
5. **Review:** note anything that went wrong or was slow, while it is fresh.

**Check:** every phone shows as inactive (or a scan says **This phone isn't registered**), and the reports are saved.

## Quick troubleshooting

| Problem | Fix |
| --- | --- |
| Scan says **This card isn't recognised** | Wrong event's card, an old card that was regenerated, or a damaged print. Look the guest up in Admin → **Manage QR**. |
| **This card has been cancelled** | The card was regenerated. Use the newest QR. |
| **No drinks left on this card** | The guest has used their allowance. Admin shows their history in **Orders**. |
| Strip stays **Offline** | Check the phone's network. Scans are saved. Tap the strip → **Check now** when back online. |
| **This phone isn't registered** | The phone was revoked, or built with the wrong key file. See section 6c. |
| Import says "Check guest details on row N" | Nothing was imported. That row has a blank name, Staff ID or department, a guest type other than staff or manager, or an invalid allowance. Fix it and import again. |
| `register-device` says a label is already in use | That label is active on another phone. Use a new label, or `replace-device`. |
