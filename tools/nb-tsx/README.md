# nb-tsx

A Bun compiler for NativeBit Run-Once TSX. It installs zero npm packages. The
tool has no `package.json`, `node_modules`, or external type declarations.
It requires Bun 1.4.5 or later, because the type check uses `bun check`.

## Compile an app

1. Generate the TypeScript contract with WebBit's `webbit-tsgen`. Include
   [runtime.d.ts](runtime.d.ts) in the app's TypeScript project, along with this
   module augmentation. Adjust the relative path to the generated file.

   ```ts
   import type { Operations as GeneratedOperations } from "./generated/taskdesk.contract";

   declare module "@nativebit/tsx" {
     interface Operations extends GeneratedOperations {}
   }
   ```

2. Set `jsx: "react-jsx"`, `jsxImportSource: "@nativebit/tsx"`, and use
   `moduleResolution: "bundler"` in the app's `tsconfig.json`. Include the entry
   and its declarations. Keep the app portable by using ES2023 APIs and the
   NativeBit primitives.

3. Compile with the original Contract IR.

   ```sh
   bun run tools/nb-tsx/cli.ts client/TaskDeskSlice.tsx \
     -p client/tsconfig.json --out-dir client/dist \
     --ir client/taskdesk.ir.json --export TaskDeskSlice
   ```

   To use the generated contract alone, replace `--ir FILE` with
   `--contract client/generated/taskdesk.contract.ts --contract-version taskdesk@0.1.0`.
   Omit `--export` for a default component export. If the embedding host supplies
   a contract digest, pass the matching lowercase hex with `--contract-sha256`.

The compiler runs Bun's TypeScript checker on the unchanged project with
strict, exact optional property, and ES2023 library settings. The source graph
uses checked TypeScript files. Compiler directives that suppress checking
and non-file runtime imports are rejected. It preserves upstream
`TSxxxx` diagnostics and adds `NBTSX-401` on failure. A successful compile
writes `app.bundle.js` and `row_templates.ir.json`. The bundle's default ESM
export equals `globalThis.__nbApp`. The sibling manifest is embedded verbatim
as `globalThis.__nbRowTemplatesJson`.

## Restricted JSX

- Import primitive tags directly from `@nativebit/tsx`. Named import aliases
  work and reserve those names for primitive tags in that module. Compose
  components by calling setup functions and placing their results in JSX.
- `createSignal` returns a getter and setter. Pass the getter, or a function
  reading it, to a reactive prop such as `<Text text={selectedId} />` or
  `<Show when={visible}>`. Dispatch queues updates. The host calls `flush()`
  before publishing a frame.
- A field binds to its form and a literal pointer. Use `openForm` during setup
  to provide a base revision and readable seed. A literal form name with an
  explicit operation type, such as `<Field<"tasks_update"> form="edit_task"
  pointer="/title" />`, shares one form per name with an empty seed and base
  revision. The compiler checks each literal pointer against the selected
  contract. The host applies its contract checks to the seed and pointer.
  A literal `widget` picks `text`, `enum`, `stepper`, `checkbox` or
  `multiline`, which keeps line breaks and moves the caret between lines. A
  literal `styleId` from 0 to 2147483647 styles the field's text.
  Use `readFormStatus(form)` to read frozen intent handles and other public
  status. A status-based `Show` can take a form or named form. Without a form,
  it is visible when any form in that mount has the requested status.
- Use `Button onAction` for discrete handlers. The single-form shorthands
  `submit_edit`, `conflict_reload`, `conflict_keep`, `conflict_cancel`,
  `replay_frozen`, and `reconcile_frozen` run through the frozen form ABI.
  `styleId` selects the host's style. `layout` accepts the descriptive labels
  used in the design example.
- `VirtualList` requires a literal `id` (or separate `templateId`), positive
  literal `rowHeight`, and an inline `rowTemplate` object. Use a literal
  `"$row.title"` for a text slot or
  `{ kind: "badge", field: "priority", prefix: "P", styleId: 12 }` for a styled
  slot. The supported kinds are `text`, `badge`, and `bool_badge`. Fields must
  be known and readable. Both contract formats certify input pointers and
  output fields, including object properties inside list response arrays.
  Fields marked write-only in any operation are excluded from row templates.
- Put row clicks in the optional static `onClickAction` member of the template.
  JS receives the name and stable row key through the discrete `onAction`
  handler. Rows and selection can be driven by local `createSignal` getters.
  Literal data and expressions over checked scalar constants also work. A boolean source
  switches synthetic rows between 0 and 100,000. A numeric source sets the
  synthetic count. An array source supplies rows with stable `id` keys.
  The native host consumes the IR for scrolling and row reuse.
- `FocusScope` is a box with `trap`, `autoFocus` and `restoreFocus` flags,
  each a literal or a signal getter. Turning `autoFocus` on moves focus to the
  first visible control inside. Turning `restoreFocus` off hands focus back to
  the node that held it when it was turned on. A hidden scope, such as one
  inside `Show` while `when` is false, has no flags: hiding it hands focus
  back and showing it again focuses inside. A trap also stops shortcut
  bubbling, so a trapped scope carries its own `Keymap`. Add the literal
  `roving="horizontal"` to move focus within the group with Left and Right.
- `Keymap` binds shortcuts to its parent node; at top level it binds to the
  mount root, the only node reached while nothing has focus. Each element
  takes one `Keymap`. `bindings` is an inline literal table from a chord to an
  action name, such as `{ "Mod+S": "save", Escape: "close" }`. `Mod` means
  Meta on Apple platforms and Ctrl elsewhere; a table may not repeat a chord
  under either reading. Hosts report a printable key unshifted, so `Shift`
  takes a letter, or a digit beside `Mod`, `Ctrl` or `Meta`, and `Alt` takes a
  letter or digit beside one of those. The compiler moves the table into the
  manifest's `keymaps`, and keys are routed natively. A hidden keymap answers
  no key. A hit calls `onAction` once with the action.
- An action has one handler per mount. The `onAction` of a `Button`, `Keymap`
  or `VirtualList` (for its row `onClickAction`) owns the names it handles,
  and no two may own one. Without `onAction` they dispatch each name to its
  owner in the same module, or to a form shorthand; a name with neither is
  rejected.
- Import the runtime by name, as in `import { Keymap } from "@nativebit/tsx"`.
  Namespace, default and quoted-name imports, re-exports and `import()` of
  `@nativebit/tsx`, anywhere in the module, are rejected.
- A script keymap's node carries the action scope `0x4E425458`, reserved for
  this runtime; a native host must not use it for its own keymaps.

The static gate reports file, line, and column for managed-field controls
(`NBTSX-101`), dynamic pointers, field widgets or field styles (`102`),
dynamic list rendering (`201`), invalid or secret row slots (`202`), unsupported escape hatches (`301`),
non-literal keymap tables (`302`), invalid chords, action names or table
counts (`303`), and actions without exactly one handler (`304`).

## Embedding

The lifecycle exposes `load`, `mount`, `dispatch`, `flush`, `drain`,
`dispose`, and `close`. Pass the frozen ABI v1 metadata JSON to `load`
with `abi_version`, `contract_version`, `contract_sha256`, and `platform`,
plus `keymaps`, the ids of the keymap tables the host loaded, in order, when
there are any. `load` returns `-5` unless they match the bundle's manifest.
The embedding host resolves accepted-frame actions and owns the job queue
and generation checks. An action name belongs to one mounted scope at a
time. The compiler runtime rejects a mount that would claim a name already
owned by another scope. The host invalidates a scope before JS `dispose`.
Disposing detaches signal subscriptions, clears handlers, and closes forms.

## Verify

```sh
bun run tools/nb-tsx/verify.ts
bun check --no-script -p tools/nb-tsx/tsconfig.json
```

The verifier creates isolated projects under `/tmp`. It uses a
WebBit-generated fixture to check structural contract compatibility, tests
both contract input paths, runs all seven lifecycle calls against a JS mock,
and checks each frozen diagnostic. It rebuilds weakened compiler copies to
prove the matching negative fixtures depend on the guards. The independent
suite adds cross-file, lexical, template, and disposal cases. The contract
and runtime regressions cover output slots, literal pointer authority,
derived mount values, and dispatch and form status across scopes.
