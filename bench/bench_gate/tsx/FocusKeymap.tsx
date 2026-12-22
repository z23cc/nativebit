import { Button, FocusScope, Keymap, Text, createSignal } from "@nativebit/tsx";

// The focus-keymap gate: a toolbar of two buttons, a third button after it,
// and Mod+Shift+S on the mount root.
export default function FocusKeymap() {
  const [saves, setSaves] = createSignal(0);
  const none = () => {};
  return [
    <Keymap bindings={{ "Mod+Shift+S": "save" }} onAction={() => setSaves(saves() + 1)} />,
    <FocusScope key="toolbar" roving="horizontal">
      <Button key="menu" action="menu" label="Menu" onAction={none} />
      <Button key="palette" action="palette" label="Palette" onAction={none} />
    </FocusScope>,
    <Button key="jump_top" action="jump_top" label="Top" onAction={none} />,
    <Text key="saves" text={() => `saves ${saves()}`} />,
  ];
}
