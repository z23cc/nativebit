import { Button, Field, FocusScope, Keymap, SecretField, Show, Text, VirtualList, createSignal } from "@nativebit/tsx";

export default function Smoke() {
  const [selected, select] = createSignal("");
  return [
    <Keymap bindings={{
      "Mod+K": "open_palette", K: "plain_k", "Shift+J": "shift_j", "Mod+Shift+1": "outline", "Mod+S": "save",
      "Ctrl+Alt+Q": "ctrl_alt_q",
    }} onAction={() => {}} />,
    <VirtualList id="task_row" rowHeight={40} viewportHeight={400} source={100000}
      selected={selected}
      rowTemplate={{ title: "$row.title", onClickAction: "select_task" }}
      onAction={(_, key) => select(key)} />,
    <Field<"tasks_update"> form="edit_task" pointer="/title" />,
    <SecretField<"tasks_update"> form="edit_task" pointer="/audit_note" />,
    <Field<"tasks_update"> form="edit_task" pointer="/needs_review" widget="checkbox" />,
    <Show when="has_conflict"><Text text="Conflict" /></Show>,
    <Show when="has_frozen"><Text text="Frozen" /></Show>,
    <FocusScope restoreFocus>
      <Button action="submit_edit" label="Save" />
    </FocusScope>,
    <Text text={selected} />,
    <Button action="copy_text" label="Copy text" onAction={() => {}} />,
  ];
}
