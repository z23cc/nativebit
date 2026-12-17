import { Box, Button, Field, FocusScope, Keymap, Show, Text, createSignal } from "@nativebit/tsx";

// The cmd-palette-ime gate: an editor, Mod+K opening a trapped palette that
// takes focus and gives it back, Ctrl+N moving its selection and Enter running
// the selected command.
const commands = ["列表顶部", "列表中部", "列表底部"];

export default function CmdPalette() {
  const [open, setOpen] = createSignal(false);
  const [active, setActive] = createSignal(0);
  const [ran, setRan] = createSignal("");
  return [
    <Keymap bindings={{ "Mod+K": "open_palette", "Mod+M": "toggle_mode" }}
      onAction={(action) => {
        if (action === "open_palette") {
          setActive(0);
          setOpen(true);
        }
      }} />,
    <Box key="editor">
      <Field<"bench_edit"> form="editor" pointer="/text" />
    </Box>,
    <Show when={open}>
      <FocusScope key="palette" trap={open} autoFocus={open} restoreFocus={open}>
        <Keymap bindings={{ "Ctrl+N": "next_command", Enter: "run_command" }}
          onAction={(action) => {
            if (action === "next_command") {
              setActive(Math.min(active() + 1, commands.length - 1));
            } else {
              setRan(commands[active()]!);
              setOpen(false);
            }
          }} />
        <Field<"bench_edit"> form="query" pointer="/text" />
        <Button key="candidate" action="candidate" label="Candidate" onAction={() => {}} />
      </FocusScope>
    </Show>,
    <Text key="status" text={() => `active ${active()} ran ${ran()}`} />,
  ];
}
