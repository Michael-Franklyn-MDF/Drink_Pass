// Copies the active logo concept (brand/active.json) into the Admin web app
// and the bartender app, rendering the PNGs each platform needs.
//
//   node tool/sync-brand.mjs            copy assets and regenerate app icons
//   node tool/sync-brand.mjs --no-icons skip flutter_launcher_icons
//
// Needs flutter_launcher_icons as a global tool (kept out of the app's
// dependencies, which it would otherwise downgrade):
//   dart pub global activate flutter_launcher_icons 0.14.4
//
// To switch concepts, change "concept" in brand/active.json and run again.

import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const { concept } = JSON.parse(readFileSync(join(root, "brand/active.json"), "utf8"));
const src = join(root, "brand", concept);
const read = (file) => readFileSync(join(src, file), "utf8");
const out = (path) => {
  const full = join(root, path);
  mkdirSync(dirname(full), { recursive: true });
  return full;
};

// ---- Rendering ------------------------------------------------------------

const browser = await chromium.launch();
const page = await browser.newPage();

/** Render SVG markup to a PNG of exactly width x height, transparent. */
async function png(svg, path, width, height = width) {
  const sized = svg.replace(/ width="[^"]*" height="[^"]*"/, "");
  await page.setViewportSize({ width, height });
  await page.setContent(
    `<style>html,body{margin:0;background:transparent}svg{display:block;width:${width}px;height:${height}px}</style>${sized}`,
  );
  await page.screenshot({ path: out(path), omitBackground: true, clip: { x: 0, y: 0, width, height } });
}

// ---- Admin web app ----------------------------------------------------------

for (const file of ["mark.svg", "mark-on-light.svg", "lockup-horizontal.svg"]) {
  copyFileSync(join(src, file), out(`public/assets/brand/${file}`));
}
copyFileSync(join(src, "favicon.svg"), out("public/favicon.svg"));
await png(read("favicon.svg"), "public/favicon-32.png", 32);
// iOS rounds the corners itself, so the touch icon is the square app icon.
await png(read("app-icon.svg"), "public/apple-touch-icon.png", 180);

// ---- Bartender app ----------------------------------------------------------

const flutter = "bartender";
// Launch reveal artwork, drawn at 4x of its logical size (88 and 198x48).
await png(read("mark.svg"), `${flutter}/assets/branding/launch-mark.png`, 352);
await png(wordmarkSvg(read("lockup-horizontal.svg")), `${flutter}/assets/branding/launch-wordmark.png`, 792, 192);

// Sources for flutter_launcher_icons.
await png(read("app-icon.svg"), `${flutter}/assets/branding/icon/app-icon.png`, 1024);
await png(read("app-icon-foreground.svg"), `${flutter}/assets/branding/icon/foreground.png`, 1024);
await png(read("app-icon-monochrome.svg"), `${flutter}/assets/branding/icon/monochrome.png`, 1024);

// iOS launch screen image: the mark at 88pt.
const ios = `${flutter}/ios/Runner/Assets.xcassets/LaunchImage.imageset`;
await png(read("mark.svg"), `${ios}/LaunchImage.png`, 88);
await png(read("mark.svg"), `${ios}/LaunchImage@2x.png`, 176);
await png(read("mark.svg"), `${ios}/LaunchImage@3x.png`, 264);

// Android launch screens as vectors, straight from the mark's paths.
const res = `${flutter}/android/app/src/main/res/drawable`;
writeFileSync(out(`${res}/drinkpass_launch_mark.xml`), vector(read("mark.svg"), 88, 88, 0, 88 / 120));
// Android 12+ splash icon: 288dp canvas, content must fit the 192dp circle.
writeFileSync(out(`${res}/drinkpass_system_splash.xml`), vector(read("mark.svg"), 288, 288, (288 - 132) / 2, 132 / 120));

await browser.close();

if (!process.argv.includes("--no-icons")) {
  // Run as a global tool so its dependencies stay out of the app's lockfile:
  //   dart pub global activate flutter_launcher_icons 0.14.4
  // flutter_launcher_icons also rewrites an unrelated Xcode build setting
  // (ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS), so the
  // project file is put back afterwards. The icon set name is already AppIcon.
  const pbxproj = out(`${flutter}/ios/Runner.xcodeproj/project.pbxproj`);
  const project = readFileSync(pbxproj, "utf8");
  try {
    execFileSync("dart", ["pub", "global", "run", "flutter_launcher_icons"], {
      cwd: join(root, flutter),
      stdio: "inherit",
    });
  } finally {
    writeFileSync(pbxproj, project);
  }
}
console.log(`Synced brand concept "${concept}".`);

// ---- Helpers ----------------------------------------------------------------

/** The wordmark alone, cropped from the horizontal lockup, centred in a
 * 198x48 box (the launch reveal's wordmark slot). */
function wordmarkSvg(lockup) {
  const paths = [...lockup.matchAll(/<path [^>]*\/>/g)].map((m) => m[0]);
  const text = paths.at(-1);
  // In the lockup the wordmark starts at x=148 and is about 302 wide, with
  // its cap height centred on y=60. Crop to a 198:48 box around it.
  const width = 310;
  const height = (width * 48) / 198;
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="${148 - 4} ${60 - height / 2} ${width} ${height}">${text}</svg>`;
}

/** Convert the mark's <path> elements to an Android vector drawable. */
function vector(svg, size, viewport, offset, scale) {
  const paths = [...svg.matchAll(/<path ([^>]*)\/>/g)].map(([, attrs]) => {
    const get = (name) => attrs.match(new RegExp(`${name}="([^"]*)"`))?.[1];
    const evenOdd = get("fill-rule") === "evenodd" ? '\n            android:fillType="evenOdd"' : "";
    return `        <path
            android:fillColor="${get("fill")}"${evenOdd}
            android:pathData="${get("d")}" />`;
  });
  return `<?xml version="1.0" encoding="utf-8"?>
<!-- Generated by tool/sync-brand.mjs from brand/${concept}/mark.svg. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="${size}dp"
    android:height="${size}dp"
    android:viewportWidth="${viewport}"
    android:viewportHeight="${viewport}">
    <group android:translateX="${offset}" android:translateY="${offset}"
        android:scaleX="${scale}" android:scaleY="${scale}">
${paths.join("\n")}
    </group>
</vector>
`;
}
