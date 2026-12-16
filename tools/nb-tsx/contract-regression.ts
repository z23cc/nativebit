import { fromGenerated, fromIr } from "./contract.ts";

const scalar = { type: "string" };
const secret = { ...scalar, writeOnly: true };
const record = (properties: Record<string, unknown>) => ({ type: "object", properties });
const array = (items: unknown) => ({ type: "array", items });

function expect(actual: unknown, expected: unknown, context: string) {
  if (actual !== expected) throw new Error(`${context}: expected ${expected}, got ${actual}`);
}

export function verifyContractRegression() {
  const ir = fromIr({
    ir_version: 1,
    service: { title: "nested", version: "1" },
    operations: [
      {
        name: "list",
        input_schema: record({ shared: scalar, only_readable: scalar, nested: record({ "a/b~c": scalar }) }),
        output_schema: array(record({
          output_label: scalar,
          envelope: record({ rows: array(array(record({ nested_label: scalar }))) }),
          any_secret: { anyOf: [scalar, secret] },
          one_secret: { oneOf: [scalar, secret] },
          all_secret: { allOf: [scalar, secret] },
          array_secret: array(record({ private_item: secret, item_label: scalar })),
          tuple_secret: array([scalar, secret]),
        })),
      },
      {
        name: "edit",
        input_schema: record({
          shared: secret,
          only_secret: secret,
          entries: array(record({ token: secret, label: scalar })),
        }),
      },
    ],
  });
  for (const name of ["output_label", "nested_label", "item_label"]) {
    expect(ir.readable.has(name) && !ir.writeOnly.has(name), true, `IR output field ${name}`);
  }
  for (const name of ["any_secret", "one_secret", "all_secret", "array_secret", "private_item", "tuple_secret"]) {
    expect(ir.writeOnly.has(name), true, `IR secret row field ${name}`);
  }

  const generated = fromGenerated("nested.contract.ts", `
    export type UnreferencedOutput = { readonly unreferenced: string };
    export type ListOutput = ReadonlyArray<ReadonlyArray<ListItem | null>>;
    export type ListItem = {
      readonly "output_label": string;
      readonly envelope?: { readonly rows: readonly { readonly nested_label: string }[] };
      readonly list: { readonly item_label: string };
    };
    export interface Operations {
      readonly "list": {
        readonly output: ListOutput;
        readonly readablePointer:
          | "/shared"
          | "/only_readable"
          | "/nested/a~1b~0c";
        readonly writeOnlyPointer: never;
      };
      readonly edit: {
        readonly readablePointer: | \`/entries/\${number}/label\`;
        readonly writeOnlyPointer:
          | "/shared"
          | "/only_secret"
          | "/entries"
          | \`/entries/\${number}\`
          | \`/entries/\${number}/token\`;
      };
    }
  `, "nested@1");
  for (const name of ["output_label", "nested_label", "item_label"]) {
    expect(generated.readable.has(name) && !generated.writeOnly.has(name), true, `generated output field ${name}`);
  }
  expect(generated.readable.has("unreferenced"), false, "unreferenced type cannot certify a row field");

  for (const [source, contract] of Object.entries({ ir, generated })) {
    expect(contract.pointerKind("list", "/shared"), "readable", `${source} list pointer`);
    expect(contract.pointerKind("edit", "/shared"), "writeOnly", `${source} edit pointer`);
    expect(contract.pointerKind(undefined, "/shared"), "unknown", `${source} conflicting pointer kinds`);
    expect(contract.pointerKind(undefined, "/only_readable"), "readable", `${source} readable candidate`);
    expect(contract.pointerKind(undefined, "/only_secret"), "writeOnly", `${source} writeOnly candidate`);
    expect(contract.pointerKind("missing", "/only_readable"), "unknown", `${source} unknown operation`);
    expect(contract.pointerKind("edit", "/only_readable"), "unknown", `${source} other operation's pointer`);
    expect(contract.pointerKind("list", "/output_label"), "unknown", `${source} output-only pointer`);
    expect(contract.pointerKind("list", "/nested/a~1b~0c"), "readable", `${source} escaped pointer`);
    expect(contract.pointerKind("edit", "/entries"), "writeOnly", `${source} container with a secret`);
    expect(contract.pointerKind("edit", "/entries/0/token"), "writeOnly", `${source} secret array item pointer`);
    expect(contract.pointerKind("edit", "/entries/0/label"), "readable", `${source} readable array item pointer`);
    expect(contract.pointerKind("edit", "/entries/-1/label"), "unknown", `${source} invalid array index`);
  }
}
