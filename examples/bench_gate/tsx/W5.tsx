import { Box, Field } from "@nativebit/tsx";

// The mount root is the screen's root box.
export default function W5() {
  return (
    <Box key="bench/editor" styleId={7}>
      <Field<"bench_edit"> form="editor" pointer="/text" widget="text" styleId={10} />
    </Box>
  );
}
