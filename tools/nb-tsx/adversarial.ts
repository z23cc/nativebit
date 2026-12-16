import { mkdtemp, rm } from "node:fs/promises";
import { join } from "node:path";

const contractVersion = "adversarial@1.0.0";
const generatedContract = `
declare module "@nativebit/tsx" {
  export interface Operations {
    update: {
      readonly readablePointer: "/title" | "/metadata" | "/removed";
      readonly writeOnlyPointer: "/audit_note" | "/metadata/note" | "/removed_secret";
    };
  }
}
export {};
`;

const contractIr = {
  ir_version: 1,
  service: { title: "adversarial", version: "1.0.0" },
  operations: [{
    name: "update",
    input_schema: {
      type: "object",
      properties: {
        title: { type: "string" },
        audit_note: { type: "string", writeOnly: true },
        metadata: {
          type: "object",
          properties: { note: { type: "string", writeOnly: true } },
        },
      },
    },
  }],
};

interface Fixture {
  entry: string;
  modules?: Record<string, string>;
  exportName?: string;
  generated?: boolean;
  allowJs?: boolean;
}

interface Diagnostic {
  code: string;
  file?: string;
  line?: number;
  detail?: string;
}

interface App {
  load(host: object, metaJson: string): number;
  mount(scope: number, parent: number): number;
  dispatch(action: string, payload: string, gen: number): number;
  flush(): number;
  drain(budgetMs: number): number;
  dispose(scope: number): number;
  close(): number;
}

const decoder = new TextDecoder();

function equal(actual: unknown, expected: unknown, label: string) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${label}: expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
  }
}

async function compileFixture(fixture: Fixture, expected?: Diagnostic) {
  const dir = await mkdtemp("/tmp/nb-tsx-adversarial-");
  try {
    const entry = join(dir, "entry.tsx");
    const config = join(dir, "tsconfig.json");
    const out = join(dir, "out");
    const ir = join(dir, "contract.json");
    const contract = join(dir, "contract.ts");
    await Promise.all([
      Bun.write(entry, fixture.entry),
      Bun.write(ir, JSON.stringify(contractIr)),
      Bun.write(contract, generatedContract),
      Bun.write(config, JSON.stringify({
        compilerOptions: {
          strict: true,
          ...(fixture.allowJs ? { allowJs: true } : {}),
          noEmit: true,
          target: "ES2023",
          module: "Preserve",
          moduleResolution: "bundler",
          jsx: "react-jsx",
          jsxImportSource: "@nativebit/tsx",
          types: [],
        },
        files: [entry, contract, join(import.meta.dir, "runtime.d.ts")],
      })),
      ...Object.entries(fixture.modules ?? {}).map(([name, source]) => Bun.write(join(dir, name), source)),
    ]);

    const result = Bun.spawnSync([
      process.execPath, "run", join(import.meta.dir, "cli.ts"), entry, "-p", config, "--out-dir", out,
      ...(fixture.generated ? ["--contract", contract, "--contract-version", contractVersion] : ["--ir", ir]),
      ...(fixture.exportName ? ["--export", fixture.exportName] : []),
    ], { cwd: dir });
    const output = decoder.decode(result.stdout) + "\n" + decoder.decode(result.stderr);
    if (expected) {
      const reports = [...output.matchAll(/^([^\r\n]+):(\d+):(\d+): error (NBTSX-\d+): ([^\r\n]+)/gm)];
      const file = expected.file ?? "entry.tsx";
      const found = reports.some(([, path, line, column, code]) =>
        path?.endsWith(`/${file}`) && code === expected.code && Number(column) > 0 &&
        (expected.line === undefined ? Number(line) > 0 : Number(line) === expected.line));
      if (result.exitCode === 0 || !found || (expected.detail && !output.includes(expected.detail))) {
        const location = expected.line === undefined ? file : `${file}:${expected.line}`;
        throw new Error(`expected ${expected.code} in ${location}${expected.detail ? ` (${expected.detail})` : ""}; ` +
          `exit ${result.exitCode}\n${output.trim() || "(no diagnostic)"}`);
      }
      return;
    }

    if (result.exitCode !== 0) {
      throw new Error(`compiler exited ${result.exitCode}\n${output.trim()}`);
    }
    const manifest = await Bun.file(join(out, "row_templates.ir.json")).text();
    const globals = ["__nbApp", "__nbRowTemplatesJson"];
    const original = globals.map((name) => Object.getOwnPropertyDescriptor(globalThis, name));
    try {
      const { default: app } = await import(join(out, "app.bundle.js")) as { default: App };
      equal(Reflect.get(globalThis, "__nbApp") === app, true, "global and default app identity");
      equal(Reflect.get(globalThis, "__nbRowTemplatesJson"), manifest, "embedded manifest");
      return { app, manifest: JSON.parse(manifest) as unknown };
    } finally {
      for (const [index, name] of globals.entries()) {
        const descriptor = original[index];
        if (descriptor) Object.defineProperty(globalThis, name, descriptor);
        else Reflect.deleteProperty(globalThis, name);
      }
    }
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

const metadata = JSON.stringify({
  abi_version: 1,
  contract_version: contractVersion,
  contract_sha256: "",
  platform: "headless",
});

async function fakeJsx() {
  const fake = '<Field pointer="/audit_note" value={0} />';
  const compiled = await compileFixture({ entry: `
import { Text } from "@nativebit/tsx";
// <SecretField onInput={leak} /> as any
/* <VirtualList>{rows.map(render)}</VirtualList> */
const single = '${fake}';
const double = ${JSON.stringify(fake)};
const template = \`${fake}\`;
const pattern = /<Field\u0020pointer=/;
export default () => <Text text={pattern.test(single) ? [single, double, template].join("|") : "mismatch"} />;
` });
  if (!compiled) throw new Error("expected a bundle");
  const texts: string[] = [];
  const { app, manifest } = compiled;
  equal(app.load({ nb_rt_create_text: (_s: number, _p: number, _lo: number, _hi: number, text: string) => {
    texts.push(text);
    return 3;
  } }, metadata), 0, "load");
  try {
    equal(app.mount(1, 2), 0, "mount");
    equal(texts, [`${fake}|${fake}|${fake}`], "preserved string contents");
    equal(manifest, { version: 1, contract_version: contractVersion, templates: [] }, "manifest");
  } finally {
    equal(app.close(), 0, "close");
  }
}

async function multipleComponents(exportName?: string) {
  const compiled = await compileFixture({
    entry: `
import { Text } from "@nativebit/tsx";
export { Rows } from "./rows";
export default function Home() { return <Text text="home" />; }
`,
    modules: { "rows.tsx": `
import { Box, Text as Caption, VirtualList } from "@nativebit/tsx";
function Header() { return <Caption>rows</Caption>; }
export function Rows() {
  return <Box>{Header()}<VirtualList id="rows" rowHeight={44} rowTemplate={{ title: "$row.title" }} /></Box>;
}
` },
    ...(exportName ? { exportName, generated: true } : {}),
  });
  if (!compiled) throw new Error("expected a bundle");
  const { app, manifest } = compiled;
  const texts: string[] = [];
  const lists: string[] = [];
  equal(app.load({
    nb_rt_create_box: () => 3,
    nb_rt_create_text: (_s: number, _p: number, _lo: number, _hi: number, text: string) => {
      texts.push(text);
      return 4;
    },
    nb_rt_mount_vlist: (_s: number, _p: number, _lo: number, _hi: number, id: string) => {
      lists.push(id);
      return 5;
    },
  }, metadata), 0, "load");
  try {
    equal(app.mount(1, 2), 0, "mount");
    equal(texts, [exportName ? "rows" : "home"], "selected component");
    equal(lists, exportName ? ["rows"] : [], "virtual lists created");
    if (exportName) {
      equal(manifest, {
        version: 1,
        contract_version: contractVersion,
        templates: [{
          id: "rows",
          row_height_pt: 44,
          style_id: 0,
          selected_style_id: 0,
          slots: [{ slot_id: "title", kind: "text", field: "title", fallback: "", style_id: 0 }],
        }],
      }, "cross-file manifest");
    }
  } finally {
    equal(app.close(), 0, "close");
  }
}

async function repeatedDispose() {
  const compiled = await compileFixture({ entry: `
import { Box, Button, Text, createSignal, openForm } from "@nativebit/tsx";
let setups = 0;
export default function App() {
  openForm("update", "", {});
  const [text, setText] = createSignal("mount-" + ++setups);
  return <Box><Text text={text} /><Button action="change" label="change" onAction={() => setText("changed")} /></Box>;
}
` });
  if (!compiled) throw new Error("expected a bundle");
  const { app } = compiled;
  const closed: number[] = [];
  const rendered: string[] = [];
  const updates: string[] = [];
  let form = 10;
  equal(app.load({
    nb_rt_open_form: () => ++form,
    nb_rt_close_form: (handle: number) => { closed.push(handle); return 0; },
    nb_rt_create_box: () => 3,
    nb_rt_create_text: (_s: number, _p: number, _lo: number, _hi: number, text: string) => {
      rendered.push(text);
      return 4;
    },
    nb_rt_register_action: () => 5,
    nb_rt_set_text: (_node: number, text: string) => { updates.push(text); return 0; },
  }, metadata), 0, "load");
  try {
    equal(app.mount(1, 2), 0, "first mount");
    equal(app.dispatch("change", "", 1), 0, "first dispatch");
    equal(app.flush(), 0, "flush active update");
    equal(updates, ["changed"], "active binding emitted an update");
    equal(app.dispose(1), 0, "first dispose");
    equal(app.dispose(1), 0, "repeated dispose");
    equal(closed, [11], "form closed once");
    equal(app.dispatch("change", "", 1), -1, "disposed action removed");

    equal(app.mount(1, 2), 0, "remount with reused scope handle");
    equal(rendered, ["mount-1", "change", "mount-2", "change"], "setup once per mount");
    equal(app.dispatch("change", "", 2), 0, "second dispatch");
    equal(app.dispose(1), 0, "dispose with pending update");
    equal(app.drain(0), 0, "drain disposed work");
    equal(app.flush(), 0, "flush disposed work");
    equal(updates, ["changed"], "disposed binding emitted no update");
    equal(closed, [11, 12], "each form closed once");
  } finally {
    equal(app.close(), 0, "close");
  }
  equal(closed, [11, 12], "close did not revisit disposed forms");
}

function field(body: string) {
  return `
import { Field, openForm } from "@nativebit/tsx";
export default function App() {
  const form = openForm("update", "", {});
  ${body}
}
`;
}

function list(row: string, props = 'id="rows" rowHeight={44}', prelude = "") {
  return `
import { VirtualList } from "@nativebit/tsx";
${prelude}
export default () => <VirtualList ${props} rowTemplate={${row}} />;
`;
}

const validRow = '{ title: "$row.title" }';
const rejections: [string, Fixture, Diagnostic][] = [
  ["transitive controlled Field", {
    entry: 'export { default } from "./bridge";',
    modules: {
      "bridge.ts": 'export { default } from "./invalid";',
      "invalid.tsx": field('return <Field form={form} pointer="/title" value="controlled" />;'),
    },
  }, { code: "NBTSX-101", file: "invalid.tsx", line: 5 }],
  ["real JSX inside template interpolation", {
    entry: field('return `${<Field form={form} pointer="/title" value="controlled" />}`;'),
  }, { code: "NBTSX-101", line: 5 }],
  ["real JSX after control statement", {
    entry: field('if (form.handle > 0) <Field form={form} pointer="/title" value="controlled" />;\nreturn null;'),
  }, { code: "NBTSX-101", line: 5 }],
  ["dynamic JSX alias", {
    entry: 'import { Text } from "@nativebit/tsx"; const Component = Text; export default () => <Component text="dynamic" />;',
  }, { code: "NBTSX-301" }],
  ["shadowed JSX import", {
    entry: `
import { Text as Caption } from "@nativebit/tsx";
export default function App() {
  const Caption = (_props: { text: string }) => null;
  return <Caption text="local component" />;
}
`,
  }, { code: "NBTSX-301" }],
  ["writeOnly readable Field", {
    entry: field('return <Field form={form} pointer="/audit_note" />;'),
  }, { code: "NBTSX-401", detail: "TS2322" }],
  ["writeOnly Field asserted as any", {
    entry: field('return <Field form={form} pointer={"/audit_note" as any} />;'),
  }, { code: "NBTSX-301" }],
  ["writeOnly Field asserted as a readable literal", {
    entry: field('return <Field form={form} pointer={"/audit_note" as unknown as "/title"} />;'),
  }, { code: "NBTSX-102" }],
  ["escaped writeOnly row field", {
    entry: list(String.raw`{ title: "$row.\u0061udit_note" }`),
  }, { code: "NBTSX-202", detail: "writeOnly" }],
  ["writeOnly row field in descriptor", {
    entry: list('{ title: { kind: "badge", field: "audit_note", prefix: "Note: " } }'),
  }, { code: "NBTSX-202", detail: "writeOnly" }],
  ["IR row object contains nested writeOnly field", {
    entry: list('{ label: "$row.metadata" }'),
  }, { code: "NBTSX-202", detail: "writeOnly" }],
  ["generated row object contains nested writeOnly field", {
    entry: list('{ label: "$row.metadata" }'), generated: true,
  }, { code: "NBTSX-202", detail: "writeOnly" }],
  ["dotted row field", {
    entry: list('{ title: "$row.title.name" }'),
  }, { code: "NBTSX-202" }],
  ["descriptor spread", {
    entry: list("{ ...slots }", undefined, `const slots = ${validRow};`),
  }, { code: "NBTSX-202" }],
  ["fractional slot style ID", {
    entry: list('{ title: { kind: "text", field: "title", styleId: 1.5 } }'),
  }, { code: "NBTSX-202" }],
  ["non-ASCII template ID", {
    entry: list(validRow, 'id="röws" rowHeight={44}'),
  }, { code: "NBTSX-202" }],
  ["zero row height", {
    entry: list(validRow, 'id="rows" rowHeight={0}'),
  }, { code: "NBTSX-202" }],
  ["nonfinite row height", {
    entry: list(validRow, 'id="rows" rowHeight={1e309}'),
  }, { code: "NBTSX-202" }],
  ["dynamic list mapping", {
    entry: list(validRow, 'id="rows" rowHeight={44} source={rows.map(row => row)}', 'const rows = [{ id: 1 }];'),
  }, { code: "NBTSX-201" }],
  ["duplicate template ID", {
    entry: `
import { VirtualList } from "@nativebit/tsx";
export const Other = () => <VirtualList id="rows" rowHeight={20} rowTemplate={${validRow}} />;
export default () => <VirtualList id="rows" rowHeight={44} rowTemplate={${validRow}} />;
`,
  }, { code: "NBTSX-202" }],
];

const reviewRejections: [string, Fixture, Diagnostic][] = [
  ...["document", "window", "localStorage", "fetch"].map((name): [string, Fixture, Diagnostic] => [
    `nonportable global ${name}`, { entry: `void ${name}; export default () => null;` },
    { code: "NBTSX-401", detail: "TS" },
  ]),
  ...["ignore", "expect-error", "nocheck"].map((directive): [string, Fixture, Diagnostic] => [
    `disabled TypeScript checks: ${directive}`,
    { entry: `// @ts-${directive}\nexport default () => null;` },
    { code: "NBTSX-301", line: 1, detail: "suppression" },
  ]),
  ["ambient DOM library", {
    entry: '/// <reference lib="dom" />\nvoid document; export default () => null;',
  }, { code: "NBTSX-301", detail: "type libraries" }],
  ["JavaScript import with allowJs enabled", {
    entry: 'export { default } from "./panel";',
    allowJs: true,
    modules: { "panel.jsx": "export default () => null;" },
  }, { code: "NBTSX-401", detail: "TS7016" }],
  ["JavaScript extension cannot use a declaration as a proxy", {
    entry: 'export { default } from "./panel.js";',
    allowJs: true,
    modules: {
      "panel.js": "export default () => null;",
      "panel.d.ts": "export default function panel(): null;",
    },
  }, { code: "NBTSX-301", file: "panel.js", detail: "checked project" }],
  ["non-file module specifier", {
    entry: '/// <reference path="./module.d.ts" />\nimport "data:text/javascript,export%20%7B%7D"; export default () => null;',
    modules: { "module.d.ts": 'declare module "data:*";' },
  }, { code: "NBTSX-301", detail: "module specifier" }],
  ["authority rejects readable pointer declared by stale types", {
    entry: field('return <Field form={form} pointer="/metadata" />;'),
  }, { code: "NBTSX-202", detail: "writeOnly" }],
  ["authority rejects unknown pointer declared by stale types", {
    entry: field('return <Field form={form} pointer="/removed" />;'),
  }, { code: "NBTSX-202", detail: "unknown" }],
  ["authority rejects secret pointer declared by stale types", {
    entry: field('return <SecretField form={form} pointer="/removed_secret" />;').replace("Field, openForm", "SecretField, openForm"),
  }, { code: "NBTSX-202", detail: "unknown" }],
  ...[
    "const x: any = 1; void x;",
    "type Any = any; const x: Any = 1; void x;",
    "void ([1] as [any]);",
  ].map((statement): [string, Fixture, Diagnostic] => [
    `unsupported type: ${statement}`, { entry: `${statement} export default () => null;` },
    { code: "NBTSX-301", detail: "any" },
  ]),
  ["angle any in a TypeScript module", {
    entry: 'export { default } from "./angle";',
    modules: { "angle.ts": "const x = <any>1; void x; export default () => null;" },
  }, { file: "angle.ts", code: "NBTSX-301", detail: "any" }],
  ["explicit any in a checked ambient declaration", {
    entry: '/// <reference path="./ambient.d.ts" />\nvoid arbitrary; export default () => null;',
    modules: { "ambient.d.ts": "declare const arbitrary: any;" },
  }, { file: "ambient.d.ts", code: "NBTSX-301", detail: "any" }],
  ["nested Field type argument, controlled form", {
    entry: field('return <Field<Extract<"update", string>> form={form} pointer="/title" value="controlled" />;'),
  }, { code: "NBTSX-101", line: 5 }],
  ["nested Field type argument, dynamic pointer", {
    entry: field('const pointer = "/title"; return <Field<Extract<"update", string>> form={form} pointer={pointer} />;'),
  }, { code: "NBTSX-102", line: 5 }],
  ...["typeof", "void", "delete", "in", "instanceof"].map((keyword): [string, Fixture, Diagnostic] => {
    const tag = '<Field form={form} pointer="/title" value="controlled" />';
    const body = keyword === "delete" ? `delete (${tag} as { prop?: string }).prop;` :
      keyword === "in" ? `void ("prop" in ${tag});` :
      keyword === "instanceof" ? `void ({} instanceof (${tag} as unknown as typeof Object));` :
      `void (${keyword} ${tag});`;
    return [`JSX after ${keyword}`, { entry: field(body + " return null;") }, { code: "NBTSX-101", line: 5 }];
  }),
  ["template interpolation in row descriptor", {
    entry: list('{ title: { kind: "text", field: `${getField()}` } }', undefined, 'const getField = () => "title";'),
  }, { code: "NBTSX-201" }],
  ["non-null function call in list", {
    entry: list(validRow, 'id="rows" rowHeight={44} source={count!()}', 'const count = () => 1;'),
  }, { code: "NBTSX-201" }],
  ["parenthesized generic call in list", {
    entry: list(validRow, 'id="rows" rowHeight={44} source={(id)<number>(1)}', 'const id = <T,>(x: T) => x;'),
  }, { code: "NBTSX-201" }],
  ["tagged template in list", {
    entry: list(validRow, 'id="rows" rowHeight={44} source={count`rows`}', 'const count = (_s: TemplateStringsArray) => 1;'),
  }, { code: "NBTSX-201" }],
  ["list captures a closure through an arbitrary variable", {
    entry: list(validRow, 'id="rows" rowHeight={44} source={mapped}', 'const mapped = () => [{ id: 1 }].map(row => row);'),
  }, { code: "NBTSX-201" }],
  ["signal getter name is scoped to its setup", {
    entry: `import { createSignal, VirtualList } from "@nativebit/tsx";
const Other = () => { const [rows] = createSignal(1); return rows; };
void Other;
export default function App() {
  const rows = () => 2;
  return <VirtualList id="rows" rowHeight={44} source={rows()} rowTemplate={${validRow}} />;
}`,
  }, { code: "NBTSX-201" }],
  ["a parameter with a return annotation shadows a signal", {
    entry: `import { createSignal, VirtualList } from "@nativebit/tsx";
import type { JSX } from "@nativebit/tsx";
const [count] = createSignal(1);
void count;
export function Panel(count: () => number): JSX.Element {
  return <VirtualList id="rows" rowHeight={44} source={count()} rowTemplate={${validRow}} />;
}
export default () => Panel(() => 2);
`,
  }, { code: "NBTSX-201" }],
  ["a derived tuple is not a direct createSignal binding", {
    entry: `import { createSignal, VirtualList } from "@nativebit/tsx";
const [count] = createSignal(1).map(() => () => 2);
export default () => <VirtualList id="rows" rowHeight={44} source={count!()} rowTemplate={${validRow}} />;
`,
  }, { code: "NBTSX-201" }],
  ...[0, 1e309].map((height): [string, Fixture, Diagnostic] => [
    `invalid viewportHeight ${height}`, { entry: list(validRow,
      `id="rows" rowHeight={44} viewportHeight={${height === 0 ? "0" : "1e309"}}`) },
    { code: "NBTSX-202", detail: "viewportHeight" },
  ]),
];

async function reviewAcceptedSyntax() {
  await compileFixture({ entry: `
import { Box, VirtualList } from "@nativebit/tsx";
type Identity = <T>(v: T) => T;
const min = 1;
const max = 2;
const metadata = { Box: 1 };
const identity: Identity = (x) => x;
void identity(metadata.Box);
export default () => <Box><VirtualList id="rows" rowHeight={44}
  source={min < max && max > (0)} rowTemplate={${validRow}} /></Box>;
` });
}

export async function verifyAdversarial() {
  const cases: [string, () => Promise<unknown>][] = [
    ["fake JSX in comments, strings, template text and regex", fakeJsx],
    ["multiple components use the default export", () => multipleComponents()],
    ["multiple components use the named export and cross-file template", () => multipleComponents("Rows")],
    ["repeat dispose, remount and drop pending signal updates", repeatedDispose],
    ["valid generic type, object key and comparison", reviewAcceptedSyntax],
    ...[...rejections, ...reviewRejections].map(([name, fixture, diagnostic]): [string, () => Promise<unknown>] =>
      [name, () => compileFixture(fixture, diagnostic)]),
  ];
  const failed: string[] = [];
  for (const [name, run] of cases) {
    try {
      await run();
    } catch (error) {
      failed.push(`${name}\n  ${error instanceof Error ? error.message : String(error)}`);
    }
  }
  if (failed.length) {
    throw new Error(`${failed.length}/${cases.length} nb-tsx adversarial cases failed\n\n${failed.join("\n\n")}`);
  }
  process.stdout.write(`nb-tsx adversarial checks passed (${cases.length} cases)\n`);
}

if ((import.meta as ImportMeta & { readonly main: boolean }).main) {
  try {
    await verifyAdversarial();
  } catch (error) {
    process.stderr.write((error instanceof Error ? error.message : String(error)) + "\n");
    process.exit(1);
  }
}
