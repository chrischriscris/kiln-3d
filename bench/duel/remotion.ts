// Films with Remotion, each NAME on its own: bun remotion.ts [--still SECONDS] [--at-once N] [--mac] NAME... One line for each with the seconds, without what bundling and opening the browser take.
import { bundle } from "@remotion/bundler";
import { openBrowser, renderMedia, renderStill, selectComposition } from "@remotion/renderer";
const args = process.argv.slice(2), take = (n: string) => { const i = args.indexOf(n); return i < 0 ? undefined : args.splice(i, 2)[1]; };
const still = take("--still"), concurrency = Number(take("--at-once") ?? 0) || null, mac = args.includes("--mac");
const here = import.meta.dir, serveUrl = await bundle({ entryPoint: `${here}/index.tsx`, publicDir: `${here}/public`, outDir: `${here}/out/bundle` });
const chromiumOptions = { gl: "angle" as const }, browser = await openBrowser("chrome", { chromiumOptions });
for (const id of args.filter(a => !a.startsWith("--"))) {
  const begun = performance.now(), composition = await selectComposition({ serveUrl, id, puppeteerInstance: browser, chromiumOptions });
  if (still) await renderStill({ serveUrl, composition, frame: Math.round(+still * 30), output: `${here}/out/${id}-remotion.png`, puppeteerInstance: browser, chromiumOptions });
  else await renderMedia({ serveUrl, composition, codec: "h264", outputLocation: `${here}/out/${id}-remotion.mp4`, puppeteerInstance: browser, chromiumOptions, concurrency, muted: true, ...(mac ? { hardwareAcceleration: "if-possible" as const, videoBitrate: "12M" } : {}) });
  console.log(id, ((performance.now() - begun) / 1000).toFixed(2));
}
await browser.close({ silent: true });
