import { Box, Field } from "@nativebit/tsx";

// A bare multiline field for `tsx_multiline_wbtest.mbt`: seeds, paste, reload,
// the length budget and line edits, through QuickJS and the RuntimeHost.
export default function Multiline() {
  return (
    <Box key="editor">
      <Field<"bench_edit"> form="editor" pointer="/text" widget="multiline" />
    </Box>
  );
}
