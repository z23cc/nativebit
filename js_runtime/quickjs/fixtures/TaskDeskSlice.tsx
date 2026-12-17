import { Box, Text, Button, Show, VirtualList, Field, Keymap, SecretField, createSignal } from "@nativebit/tsx";

export function TaskDeskSlice() {
  const [selectedId, setSelectedId] = createSignal("");
  const [stress100k, setStress100k] = createSignal(false);
  return [
    <Keymap bindings={{ "Mod+K": "keyboard_select" }} onAction={() => setSelectedId("Selected by keymap")} />,
    <Box layout="row-split">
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
      <Box layout="detail-pane">
        <Text text={selectedId} />
        <Field<"tasks_update"> form="edit_task" pointer="/title" widget="text" />
        <Field<"tasks_update"> form="edit_task" pointer="/status" widget="enum" />
        <Field<"tasks_update"> form="edit_task" pointer="/priority" widget="stepper" />
        <Field<"tasks_update"> form="edit_task" pointer="/needs_review" widget="checkbox" />
        <SecretField<"tasks_update"> form="edit_task" pointer="/audit_note" />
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
      </Box>
    </Box>,
  ];
}
