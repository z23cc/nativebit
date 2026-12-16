import { Button, Field, SecretField, Text, VirtualList, createSignal } from "@nativebit/tsx";

export default function Smoke() {
  const [selected, select] = createSignal("");
  return [
    <VirtualList id="task_row" rowHeight={40} viewportHeight={400} source={100000}
      selected={selected}
      rowTemplate={{ title: "$row.title", onClickAction: "select_task" }}
      onAction={(_, key) => select(key)} />,
    <Field<"tasks_update"> form="edit_task" pointer="/title" />,
    <SecretField<"tasks_update"> form="edit_task" pointer="/audit_note" />,
    <Button action="submit_edit" label="Save" />,
    <Text text={selected} />,
  ];
}
