// Optional regeneration from the same assets and Tabler version as the website.
// No Node, SVG decoder or image conversion tool is needed by the application.
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync, copyFileSync } from "node:fs";
import { resolve, dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const web = resolve(process.argv[2] ?? join(root, "../ai-tg-bot"));
const icons = join(web, "node_modules/@tabler/icons-react");
const output = join(root, "platform/chat/assets");
const run = (tool, args, input) => execFileSync(tool, args, { input, maxBuffer: 10 << 20 });
const names = readFileSync(join(output, "icons.txt"), "utf8").trim().split("\n");
const masks = names.map(row => {
  const [name] = row.split(/[ .]/);
  const source = readFileSync(join(icons, "dist/esm/icons", "Icon" + name + ".mjs"), "utf8");
  const paths = JSON.parse(source.match(/const __iconNode = (.+);/)[1]);
  const elements = paths.map(([tag, data]) => {
    const attrs = Object.entries(data).filter(([key]) => key !== "key").map(([key, value]) =>
      key.replace(/[A-Z]/g, letter => "-" + letter.toLowerCase()) + '="' + value + '"');
    return "<" + tag + " " + attrs.join(" ") + "/>";
  });
  const style = name.endsWith("Filled") ? 'fill="white"' :
    'fill="none" stroke="white" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"';
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" ' + style + '>' + elements.join("") + "</svg>";
  const png = run("rsvg-convert", ["-w","48","-h","48"], svg);
  return run("magick", ["png:-","-alpha","extract","-depth","8","gray:-"], png);
});
writeFileSync(join(output, "icons.alpha"), Buffer.concat(masks));
copyFileSync(join(icons,"LICENSE"),join(output,"Tabler-LICENSE.txt"));
for (const [name, source] of [["standard","logo.jpg"],["burgundy","logo-burgundy.jpg"],["kashka","kashka.png"]]) {
  const args = [join(web, "assets", source), "-resize", "180x180!", "-alpha", "on"];
  if (name !== "kashka") args.push("(", "-size","180x180","xc:none","-fill","white","-draw","roundrectangle 0,0 179,179 50,50",")","-compose","DstIn","-composite");
  writeFileSync(join(output, name + ".rgba"), run("magick", [...args,"-depth","8","rgba:-"]));
}
