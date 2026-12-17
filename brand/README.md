# Drink Pass brand

Three logo concepts, each in its own folder with the same set of files:

- `served/` (active): a coupe glass with a violet tick, the bartender's
  go-ahead. Black, white and violet, matching the apps.
- `scan-glass/`: three QR finder squares and a gold tumbler ("scan to pour")
- `keyhole/`: a gold tile with a keyhole that reads as a glass ("your pass unlocks the bar")

Open `<concept>/preview.html` in a browser to see its assets at several sizes
on dark and light backgrounds.

## Switching the logo used by the apps

`active.json` names the concept the apps use. Change it, then run:

```sh
node tool/sync-brand.mjs
```

The script copies the active concept into the Admin web app (`public/`) and
the bartender app (`bartender/assets/branding/`, Android and iOS icons and
launch screens).

## Files in each concept

| File | Use |
| --- | --- |
| `mark.svg` | Symbol, full colour, for navy/dark backgrounds |
| `mark-on-light.svg` | Symbol, full colour, for light backgrounds |
| `mark-mono-dark.svg` / `mark-mono-light.svg` | One colour: navy / ivory |
| `lockup-horizontal.svg` / `lockup-stacked.svg` | Mark + wordmark, ivory text, for dark backgrounds |
| `lockup-*-on-light.svg` | Same, navy text, for light backgrounds |
| `app-icon.svg` | 1024 × 1024 app icon, full-bleed navy (the platform masks it) |
| `app-icon-foreground.svg` / `app-icon-monochrome.svg` | Android adaptive icon layers, inside the safe zone |
| `favicon.svg` | Browser tab icon, rounded navy tile |

## Served palette

| Name | Hex | Use |
| --- | --- | --- |
| Black | `#0B0B0C` | App icon, favicon and launch background |
| Ink | `#1C1C1E` | The glass on light backgrounds |
| White | `#FFFFFF` | The glass on dark backgrounds |
| Violet | `#8B7BFF` | The tick |

The one-colour marks draw the tick in the same colour as the glass. The
printed card recolours the white parts of the lockup to ink
(`src/cardImage.js`).

## Gold lounge palette (scan-glass and keyhole)

| Name | Hex | Use |
| --- | --- | --- |
| Navy | `#0F1A2B` | Background |
| Gold | `#D9A441` | Main |
| Ivory | `#F7F3E8` | Text on navy |
| Teal | `#2BB3A3` | Accent |

Contrast: navy on gold 7.76:1 and ivory on navy 15.74:1 pass 4.5:1. Ivory on
gold is 2.03:1, so text on gold is always navy.

## Wordmark

"Drink Pass" in Space Grotesk Bold, tracking −0.02em, kerned, converted to
outlines (no font needed). Space Grotesk is licensed under the SIL Open Font
License 1.1.

## Small sizes

- Served: no simplification needed; the tick is a 12-unit stroke on the 120
  grid, so it stays visible at 16px.

- Scan glass: the app icon and favicon use heavier finder rings (11px instead
  of 8px on the 120 grid), bigger inner squares and a bigger lime so the QR
  corners still read at 32px.
- Keyhole: no simplification needed.
