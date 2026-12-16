import { Button, Field, SecretField, Show, Text, VirtualList, createSignal } from "@nativebit/tsx";

export default function Smoke() {
  const [selected, select] = createSignal("");
  return [
    <VirtualList id="task_row" rowHeight={40} viewportHeight={400} source={100000}
      selected={selected}
      rowTemplate={{ title: "$row.title", onClickAction: "select_task" }}
      onAction={(_, key) => select(key)} />,
    <Field<"tasks_update"> form="edit_task" pointer="/title" />,
    <SecretField<"tasks_update"> form="edit_task" pointer="/audit_note" />,
    <Field<"tasks_update"> form="edit_task" pointer="/needs_review" widget="checkbox" />,
    <Show when="has_conflict"><Text text="Conflict" /></Show>,
    <Show when="has_frozen"><Text text="Frozen" /></Show>,
    <Button action="submit_edit" label="Save" />,
    <Text text={selected} />,
  ];
}
