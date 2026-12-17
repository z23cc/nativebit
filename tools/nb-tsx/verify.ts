import { mkdir, mkdtemp, rm } from "node:fs/promises";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { verifyAdversarial } from "./adversarial.ts";
import { verifyContractRegression } from "./contract-regression.ts";
import { verifyRuntimeRegression } from "./runtime-regression.ts";

const here = import.meta.dir;
const decode = new TextDecoder();
const hash = "a".repeat(64);

const app = `export const releaseStage = 1
import { Box, Text, Button, Show, VirtualList, Field, SecretField, FocusScope, Keymap, createSignal, type JSX } from "@nativebit/tsx";
import type { Operations, ReadablePointer, ReconcileOp, RevisionPointer, WriteOnlyPointer } from "./contract";
import type * as Native from "@nativebit/tsx";

type Eq<A, B> = [A] extends [B] ? ([B] extends [A] ? true : never) : never;
type Op = keyof Operations;
const compatible: [
  Eq<Native.ReadablePointer<Op>, ReadablePointer<Op>>,
  Eq<Native.WriteOnlyPointer<Op>, WriteOnlyPointer<Op>>,
  Eq<Native.ReconcileOp<Op>, ReconcileOp<Op>>,
  Eq<Native.RevisionPointer<Op>, RevisionPointer<Op>>,
] = [true, true, true, true];
void compatible;

export function TaskDeskSlice() {
  const [selectedId, setSelectedId] = createSignal("");
  const [stress100k, setStress100k] = createSignal(false);
  const [paletteOpen, setPaletteOpen] = createSignal(false);
  const [detailZone, setDetailZone] = createSignal(false);
  const pointer: "/title" = "/title";
  const makeSource = () => stress100k;
  void [pointer, makeSource];
  return [
    <Keymap bindings={{ "Mod+K": "open_palette", F6: "toggle_zone" }}
      onAction={(action) => {
        if (action === "open_palette") setPaletteOpen(true);
        else setDetailZone(!detailZone());
      }} />,
    <Box layout="row-split">
      <FocusScope autoFocus={() => !detailZone()}>
      <VirtualList id="task_list" templateId="task_row" rowHeight={44} viewportHeight={440}
        styleId={1} selectedStyleId={2} source={stress100k} selected={selectedId}
        rowTemplate={{
          primary: { kind: "text", field: "title", styleId: 10 },
          meta: { kind: "text", field: "$row.status", styleId: 11 },
          priority: { kind: "badge", field: "priority", prefix: "P", styleId: 12 },
          reviewBadge: { kind: "bool_badge", field: "needs_review", trueLabel: "REVIEW", styleId: 13 },
          onClickAction: "select_task",
        }}
        onAction={(actionId, rowKey) => { if (actionId === "select_task") setSelectedId(rowKey); }}
      />
      </FocusScope>
      <FocusScope layout="detail-pane" autoFocus={detailZone}>
        <Keymap bindings={{ "Mod+S": "submit_edit", "Mod+Shift+X": "stress" }} />
        <Text text={selectedId} />
        <Field<"tasks_update"> form="edit_task" pointer="/title" widget="text" />
        <Field<"tasks_update"> form="edit_task" pointer="/status" widget="enum" />
        <Field<"tasks_update"> form="edit_task" pointer="/priority" widget="stepper" />
        <Field<"tasks_update"> form="edit_task" pointer="/needs_review" widget="checkbox" />
        <Field<"tasks_update"> form="edit_task" pointer="/title" widget="multiline" styleId={14} />
        <SecretField<"tasks_update"> form="edit_task" pointer="/audit_note" styleId={14} />
        <Button action="stress" label="100k" onAction={() => setStress100k(true)} />
        <Button action="submit_edit" label="Save Task" />
        <Show when="has_conflict">
          <Button action="conflict_reload" label="Reload Server" />
          <Button action="conflict_keep" label="Rebase &amp; Keep Mine" />
        </Show>
        <Show when="has_frozen">
          <Button action="replay_frozen" label="Replay Same Key" />
          <Button action="reconcile_frozen" label="Reconcile Read" />
        </Show>
      </FocusScope>
      <Show when={paletteOpen}>
        <FocusScope roving="horizontal" trap={paletteOpen} autoFocus={paletteOpen} restoreFocus={paletteOpen}>
          <Keymap bindings={{ Escape: "close_palette" }} onAction={() => setPaletteOpen(false)} />
          <Button action="palette_run" label="Run" onAction={() => setPaletteOpen(false)} />
        </FocusScope>
      </Show>
    </Box>,
  ];
}
`;

function assert(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}

function unchangedReplace(text: string, from: string, to: string) {
  assert(text.indexOf(from) >= 0 && text.indexOf(from) === text.lastIndexOf(from),
    `mutation must change exactly one ${JSON.stringify(from)}`);
  return text.replace(from, to);
}

function location(text: string, word: string, after = "") {
  const offset = text.indexOf(word, after ? text.indexOf(after) + after.length : 0);
  assert(offset >= 0, `missing diagnostic marker ${word}`);
  const lines = text.slice(0, offset).split("\n");
  return `TaskDeskSlice.tsx:${lines.length}:${lines.at(-1)!.length + 1}`;
}

const config = {
  compilerOptions: {
    strict: true, exactOptionalPropertyTypes: true, noEmit: true, types: [],
    lib: ["ES2023"], target: "ES2023",
    module: "ESNext", moduleResolution: "bundler", jsx: "react-jsx", jsxImportSource: "@nativebit/tsx",
  },
  include: ["*.ts", "*.tsx"],
};

const augment = `import type { Operations as Generated } from "./contract";
declare module "@nativebit/tsx" { interface Operations extends Generated {} }
`;

function combined(result: BunRuntime.SpawnResult) {
  return decode.decode(result.stdout) + decode.decode(result.stderr);
}

function verifyRuntime(root: string) {
  // The smoke program loads the bundle as ESM against a plain JS host.
  const result = Bun.spawnSync([process.execPath, "run", join(here, "fixtures/host-smoke.mjs"),
    pathToFileURL(join(root, "out/app.bundle.js")).href, join(root, "out/row_templates.ir.json"), hash]);
  assert(result.exitCode === 0, combined(result));
}

interface Case {
  code: number;
  from: string;
  to: string;
  marker: string;
  after?: string;
  typeError?: true;
  weakenedCode?: number;
  mutation?: { file: string; from: string; to: string };
}

const title = 'pointer="/title" widget="text"';
// Each malformed action is last so the mutant can keep the valid prefix.
const literalActionMutation = {
  file: "keymaps.ts", from: 'dynamic(parser, value?.start ?? key.start, "an action that is not a string literal");',
  to: "break;",
};
const borrowerMutation = {
  file: "keymaps.ts", from: "if (!owners.has(action) && !shorthandActions.has(action)) {",
  to: "if (Boolean(false) && !owners.has(action) && !shorthandActions.has(action)) {",
};
const ownerMutation = {
  file: "keymaps.ts", from: "if (owners.has(action)) {", to: "if (Boolean(false) && owners.has(action)) {",
};
const wholeImportMutation = { file: "emitter.ts", from: "if (whole) fail(byNameOnly);", to: "" };
const dynamicImportMutation = {
  file: "emitter.ts", from: 'if (stringValue(specifier) === runtime && previous?.text !== "typeof") {',
  to: "if (Boolean(false)) {",
};
// Distinct one-binding tables: with the slice's two before them, the last is
// the 257th.
const manyKeymaps = ["Mod+", "Ctrl+", "Meta+", "Mod+Alt+", "Ctrl+Alt+", "Meta+Alt+", "Mod+Shift+", "Ctrl+Shift+"]
  .flatMap((mods) => [..."ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"].map((key) => mods + key)).slice(0, 255);
const negative: Case[] = [
  {
    code: 305,
    from: 'roving="horizontal"',
    to: 'roving={("horizontal" as const)}',
    marker: "roving",
    mutation: {
      file: "emitter.ts", from: 'if (tag === "FocusScope" && prop.name === "roving" && literal(prop.value) !== "horizontal")',
      to: 'if (Boolean(false) && tag === "FocusScope" && prop.name === "roving" && literal(prop.value) !== "horizontal")',
    },
  },
  {
    code: 401, from: title, to: 'pointer="/audit_note" widget="text"', marker: "pointer=",
    typeError: true, weakenedCode: 202, mutation: {
      file: "runtime.d.ts", from: "pointer: ReadablePointer<NoInfer<N>>;",
      to: "pointer: ReadablePointer<NoInfer<N>> | WriteOnlyPointer<NoInfer<N>>;",
    },
  },
  {
    code: 101, from: title, to: title + ' value="controlled"', marker: "value=",
    mutation: { file: "emitter.ts", from: 'if (prop.name === "value" || prop.name === "onInput")',
      to: 'if (Boolean(false) && (prop.name === "value" || prop.name === "onInput"))' },
  },
  {
    code: 102, from: title, to: 'pointer={pointer} widget="text"', marker: "pointer=",
    mutation: { file: "emitter.ts", from: 'parser.fail(prop?.start ?? node.start, 102, "pointer must be a string literal");',
      to: 'void pointer;' },
  },
  {
    code: 102, from: title, to: 'pointer="/title" widget={pointer ? "multiline" : "text"}', marker: "widget=",
    mutation: { file: "emitter.ts", from: "if (widget && !widgets.has(literal(widget.value) as string)) {",
      to: "if (Boolean(false)) {" },
  },
  {
    code: 102, from: title, to: title + " styleId={pointer.length}", marker: "styleId=", after: title,
    mutation: { file: "emitter.ts", from: "if (style && !(typeof id === \"number\" && Number.isInteger(id) && id >= 0 && id <= 0x7fffffff)) {",
      to: "if (Boolean(false)) {" },
  },
  {
    code: 102, from: title, to: title + " styleId={2147483648}", marker: "styleId=", after: title,
    mutation: { file: "emitter.ts", from: "&& id >= 0 && id <= 0x7fffffff)) {", to: "&& id >= 0)) {" },
  },
  {
    code: 201, from: "source={stress100k}", to: "source={makeSource()}", marker: "makeSource()", after: "viewportHeight={440}",
    mutation: { file: "emitter.ts", from: "      validateList(parser, node, bindings);",
      to: "      if (Boolean(false)) validateList(parser, node, bindings);" },
  },
  {
    code: 202, from: 'field: "title"', to: 'field: "audit_note"', marker: '"audit_note"',
    mutation: { file: "contract.ts", from: "if (containsSecret(child)) target.writeOnly.add(name);",
      to: "if (Boolean(false) && containsSecret(child)) target.writeOnly.add(name);" },
  },
  {
    code: 301, from: "void [pointer, makeSource];", to: "void [pointer as any, makeSource];", marker: "as any",
    mutation: { file: "parser.ts", from: 'if (!member && !this.isPropertyKey(token))',
      to: 'if (Boolean(false) && !member && !this.isPropertyKey(token))' },
  },
  {
    code: 101, from: title, to: title + " onInput={(_value) => {}}", marker: "onInput=",
  },
  {
    code: 301, from: 'layout="row-split"', to: '{...{layout: "row-split"}}', marker: "{...{layout",
  },
  {
    code: 302, from: '"Mod+Shift+X": "stress"', to: '"Mod+Shift+X": "str" + "ess"', marker: '"str"',
    mutation: literalActionMutation,
  },
  {
    code: 302, from: '{ Escape: "close_palette" }', to: '{ F8: "close_palette", ...{ Escape: "close_palette" } }',
    marker: "...{ Escape",
    mutation: {
      file: "keymaps.ts", from: 'if (key.text === "...") dynamic(parser, key.start, "a spread");',
      to: 'if (key.text === "...") break;',
    },
  },
  {
    code: 302, from: 'Escape: "close_palette"', to: 'F8: "close_palette", Escape: () => "close_palette"',
    marker: '() => "close',
    mutation: literalActionMutation,
  },
  {
    code: 302, from: 'F6: "toggle_zone"', to: 'F6: String(detailZone())', marker: "String(detailZone",
    mutation: literalActionMutation,
  },
  {
    code: 302, from: '"Mod+K": "open_palette", F6: "toggle_zone"',
    to: 'F6: "toggle_zone", ["Mod+K"]: "open_palette"', marker: '["Mod+K"]',
    mutation: {
      file: "keymaps.ts", from: 'if (key.text === "[") dynamic(parser, key.start, "a computed key");',
      to: 'if (key.text === "[") break;',
    },
  },
  {
    code: 303, from: '"Mod+Shift+X"', to: '"Mod+Tab"', marker: '"Mod+Tab"',
    mutation: {
      file: "keymaps.ts", from: 'if (key === "Tab") return { error: "Tab belongs to focus traversal" };',
      to: 'if (key === "Tab") return chord;',
    },
  },
  {
    code: 303, from: '"Mod+Shift+X"', to: '"Mod+Ctrl+X"', marker: '"Mod+Ctrl+X"',
    mutation: {
      file: "keymaps.ts", from: 'return { error: "Mod already means Meta on Apple platforms and Ctrl elsewhere" };',
      to: "return chord;",
    },
  },
  {
    code: 304, from: '"Mod+S": "submit_edit"', to: '"Mod+S": "no_such_action"', marker: '"no_such_action"',
    mutation: borrowerMutation,
  },
  {
    code: 304, from: '<Button action="palette_run" label="Run" onAction={() => setPaletteOpen(false)} />',
    to: '<Button action="palette_run" label="Run" />', marker: 'action="palette_run"',
    mutation: borrowerMutation,
  },
  {
    code: 304, from: 'F6: "toggle_zone"', to: 'F6: "stress"', marker: 'action="stress"',
    mutation: ownerMutation,
  },
  {
    code: 304, from: '{ Escape: "close_palette" }', to: '{ Escape: "close_palette", F7: "toggle_zone" }',
    marker: '"toggle_zone" }', after: "<FocusScope roving=",
    mutation: ownerMutation,
  },
  {
    code: 303, from: '"Mod+Shift+X": "stress"', to: '"Ctrl+S": "stress"', marker: '"Ctrl+S"',
    mutation: { file: "keymaps.ts", from: "const as = resolved(chord, primary);", to: "const as = chord;" },
  },
  {
    code: 303, from: '"Mod+Shift+X"', to: '"Shift+1"', marker: '"Shift+1"',
    mutation: {
      file: "keymaps.ts", from: 'if (mods.has("Shift") && !(letter || (digit && command))) {',
      to: 'if (Boolean(false) && mods.has("Shift") && !(letter || (digit && command))) {',
    },
  },
  {
    code: 303, from: '"Mod+Shift+X"', to: '"Alt+X"', marker: '"Alt+X"',
    mutation: {
      file: "keymaps.ts", from: 'if (mods.has("Alt") && !((letter || digit) && command)) {',
      to: 'if (Boolean(false) && mods.has("Alt") && !((letter || digit) && command)) {',
    },
  },
  {
    code: 303, from: '<Keymap bindings={{ Escape: "close_palette" }} onAction={() => setPaletteOpen(false)} />',
    to: '<Keymap bindings={{ Escape: "close_palette" }} onAction={() => setPaletteOpen(false)} />' +
      '<Keymap bindings={{ F9: "close_palette" }} />',
    marker: "<Keymap bindings={{ F9",
    mutation: { file: "emitter.ts", from: "if (nested.length > 1) {", to: "if (Boolean(false)) {" },
  },
  {
    code: 303, from: "<Text text={selectedId} />",
    to: "<Text text={selectedId} />" + manyKeymaps.map((chord) =>
      `<Box><Keymap bindings={{ "${chord}": "submit_edit" }} /></Box>`).join(""),
    marker: `<Keymap bindings={{ "${manyKeymaps.at(-1)}"`,
    mutation: { file: "emitter.ts", from: "if (!previous && keymaps.size >= maxKeymaps) {", to: "if (Boolean(false)) {" },
  },
  {
    code: 301, from: 'import type * as Native from "@nativebit/tsx";',
    to: 'import type * as Native from "@nativebit/tsx";\nimport * as nb from "@nativebit/tsx";\nvoid nb;',
    marker: "import * as nb",
    mutation: wholeImportMutation,
  },
  {
    code: 301, from: 'import type * as Native from "@nativebit/tsx";',
    to: 'import type * as Native from "@nativebit/tsx";\nimport * as from from "@nativebit/tsx";\nvoid from;',
    marker: "import * as from", mutation: wholeImportMutation,
  },
  {
    code: 301, from: 'import type * as Native from "@nativebit/tsx";',
    to: 'import type * as Native from "@nativebit/tsx";\nimport { "Keymap" as QuotedKeymap } from "@nativebit/tsx";\nvoid QuotedKeymap;',
    marker: 'import { "Keymap"',
    mutation: { file: "emitter.ts", from: "if (imported.kind !== \"word\") fail(byNameOnly);", to: "" },
  },
  {
    code: 301, from: "void [pointer, makeSource];", to: 'void [pointer, makeSource, import("@nativebit/tsx")];',
    marker: 'import("@nativebit', mutation: dynamicImportMutation,
  },
  {
    code: 301, from: '<Button action="palette_run" label="Run" onAction={() => setPaletteOpen(false)} />',
    to: '<Button action="palette_run" label="Run" onAction={() => { void import("@nativebit/tsx"); setPaletteOpen(false); }} />',
    marker: 'import("@nativebit', mutation: dynamicImportMutation,
  },
  {
    code: 304, from: 'onAction={(actionId, rowKey) => { if (actionId === "select_task") setSelectedId(rowKey); }}',
    to: "", marker: "rowTemplate={{", mutation: borrowerMutation,
  },
  {
    code: 304, from: '<Button action="stress" label="100k"',
    to: '<Button action="select_task" label="Clear" onAction={() => setSelectedId("")} /><Button action="stress" label="100k"',
    marker: 'action="select_task"', mutation: ownerMutation,
  },
  {
    code: 401, from: "onAction={(action) => {", to: 'onAction={(action: "open_palette") => {',
    marker: "onAction=", after: '<Keymap bindings={{ "Mod+K"', typeError: true,
  },
  {
    code: 401, from: '<Keymap bindings={{ Escape: "close_palette" }} onAction={() => setPaletteOpen(false)} />',
    to: '<Keymap bindings={{ Escape: "close_palette" }} onAction={() => setPaletteOpen(false)}><Text text="Child" /></Keymap>',
    marker: "Keymap", after: "<FocusScope roving=", typeError: true, weakenedCode: 302,
    mutation: { file: "runtime.d.ts", from: "    bindings: B;", to: "    bindings: B;\n    children?: unknown;" },
  },
  {
    code: 303, from: '"Mod+Shift+X"', to: '"Mod+s"', marker: '"Mod+s"',
    mutation: {
      file: "keymaps.ts", from: "if (seen[primary].has(as)) {", to: "if (Boolean(false) && seen[primary].has(as)) {",
    },
  },
  {
    code: 303, from: '"Mod+S": "submit_edit", "Mod+Shift+X"',
    to: '"Mod+Shift+S": "submit_edit", "Shift+Mod+S"', marker: '"Shift+Mod+S"',
  },
  {
    code: 304, from: 'Escape: "close_palette" }} onAction={() => setPaletteOpen(false)}',
    to: 'Escape: "close_palette" }} onAction={paletteOpen() ? () => setPaletteOpen(false) : () => {}}',
    marker: "onAction=", after: '<Keymap bindings={{ Escape:',
    mutation: {
      file: "keymaps.ts", from: "if (handler && !handlerShape(expressionTokens(handler)))",
      to: "if (Boolean(false) && handler && !handlerShape(expressionTokens(handler)))",
    },
  },
];

async function verify(root: string) {
  await Bun.write(join(root, "tsconfig.json"), JSON.stringify(config));
  await Bun.write(join(root, "augment.d.ts"), augment);
  const runtime = await Bun.file(join(here, "runtime.d.ts")).text();
  await Bun.write(join(root, "runtime.d.ts"), runtime);
  const contract = await Bun.file(join(here, "fixtures/taskdesk.contract.ts")).text();
  await Bun.write(join(root, "contract.ts"), contract);
  const ir = join(here, "fixtures/taskdesk.ir.json");

  const entry = join(root, "TaskDeskSlice.tsx");
  const cli = join(here, "cli.ts");
  function build(tool: string, out: string, input: string[]) {
    return Bun.spawnSync([process.execPath, "run", tool, entry, "-p", join(root, "tsconfig.json"),
      "--out-dir", join(root, out), "--export", "TaskDeskSlice", "--contract-sha256", hash, ...input]);
  }
  await Bun.write(entry, app);
  const positive = build(cli, "out", ["--ir", ir]);
  assert(positive.exitCode === 0, combined(positive));
  verifyRuntime(root);
  const generated = ["--contract", join(root, "contract.ts"), "--contract-version", "taskdesk@0.1.0"];
  const typed = build(cli, "out-generated", generated);
  assert(typed.exitCode === 0, combined(typed));
  const manifest = "row_templates.ir.json";
  assert(await Bun.file(join(root, "out", manifest)).text() ===
    await Bun.file(join(root, "out-generated", manifest)).text(), "contract inputs disagree on template IR");

  const tools = ["bindings.ts", "keymaps.ts", "list-analysis.ts", "cli.ts", "compiler.ts", "contract.ts", "emitter.ts", "parser.ts", "runtime.ts", "templates.ts"];
  for (const [i, item] of negative.entries()) {
    const source = unchangedReplace(app, item.from, item.to);
    await Bun.write(entry, source);
    const result = build(cli, "reject", ["--ir", ir]);
    const log = combined(result);
    assert(result.exitCode !== 0 && log.includes(`error NBTSX-${item.code}:`), log);
    const at = location(source, item.marker, item.after);
    if (item.typeError) {
      const [file, line, column] = at.split(":");
      assert(log.includes(`${file}(${line},${column}): error TS2322:`), log);
      assert(log.includes("TaskDeskSlice.tsx:1:1: error NBTSX-401:"), log);
    } else {
      assert(log.includes(`${at}: error NBTSX-${item.code}:`), log);
      assert(!/error TS\d+/.test(log), "static diagnostic was reached through a broken TS fixture");
    }
    const mutation = item.mutation;
    if (!mutation) continue;
    const dir = join(root, "mutants", String(i));
    await mkdir(dir, { recursive: true });
    if (mutation.file === "runtime.d.ts") {
      await Bun.write(join(root, mutation.file), unchangedReplace(runtime, mutation.from, mutation.to));
    }
    for (const file of tools) {
      const original = await Bun.file(join(here, file)).text();
      await Bun.write(join(dir, file), file === mutation.file
        ? unchangedReplace(original, mutation.from, mutation.to) : original);
    }
    const weakened = build(join(dir, "cli.ts"), "mutated", ["--ir", ir]);
    if (item.weakenedCode) {
      const weakenedLog = combined(weakened);
      assert(weakened.exitCode !== 0 && weakenedLog.includes(`error NBTSX-${item.weakenedCode}:`) && !weakenedLog.includes("TS2322"),
        `the compiler must catch the weakened TypeScript declaration:\n${weakenedLog}`);
    } else {
      assert(weakened.exitCode === 0, `NBTSX-${item.code} mutation survived:\n${combined(weakened)}`);
    }
    await Bun.write(join(root, "runtime.d.ts"), runtime);
  }
  process.stdout.write("nb-tsx TaskDeskSlice, lifecycle, diagnostics and guard mutations passed\n");
}

const workspace = await mkdtemp("/tmp/nb-tsx-verify-");
try {
  await verify(workspace);
  await verifyAdversarial();
  verifyContractRegression();
  await verifyRuntimeRegression();
} finally {
  await rm(workspace, { recursive: true, force: true });
}
