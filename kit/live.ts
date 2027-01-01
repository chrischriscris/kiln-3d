/// Keeps a film open while its program is written: every time that is saved it runs again, and the window shows the same moment as it is now.
///     bun kit/live.ts path/to/film.ts        (--no-window only keeps the files up to date)
import { spawn } from "node:child_process";
import { existsSync, watch } from "node:fs";
import { dirname, resolve } from "node:path";

const program = process.argv.slice(2).find((a) => !a.startsWith("-")), kiln = process.env.KILN ?? "kiln";
if (!program || !existsSync(program)) {
  console.error("bun kit/live.ts PROGRAM.ts, a program that prints where it wrote its film");
  process.exit(1);
}
let open = !process.argv.includes("--no-window"), busy = false, again = false;
const run = async () => {
  if (busy) return void (again = true);
  busy = true;
  const t = performance.now(), p = Bun.spawn(["bun", resolve(program)], { stdout: "pipe", stderr: "inherit" }), out = (await new Response(p.stdout).text()).trim(), well = (await p.exited) === 0;
  // Mistakes are on the screen by now, and the window keeps what it has.
  console.log(well ? `${new Date().toLocaleTimeString()}  written in ${((performance.now() - t) / 1000).toFixed(1)} s` : `${new Date().toLocaleTimeString()}  not written`);
  const film = out.split("\n").at(-1) ?? "";
  if (well && open && film.endsWith(".json")) {
    open = false;
    spawn(kiln, ["app", film, "--fast"], { stdio: "ignore", detached: true }).on("error", () => console.error(`can't run ${kiln}; say where it is with KILN=`)).unref();
  }
  busy = false;
  if (again) (again = false), run();
};
let soon: Timer | undefined;
// Editors write a file more than once.
for (const dir of new Set([dirname(resolve(program)), import.meta.dir])) watch(dir, { recursive: dir !== import.meta.dir }, (_, f) => {
  if (f && /\.(ts|svg|json)$/.test(f) && !f.includes(".cache")) clearTimeout(soon), (soon = setTimeout(run, 60));
});
run();
