import { Box, Field, Text } from "@nativebit/tsx";

// The mount root is the screen's root box. The log labels' text is the
// host's: it writes each label, found by its own style, as the stream arrives.
export default function W3() {
  return [
    <Box key="bench/editor" styleId={6}>
      <Field<"bench_edit"> form="editor" pointer="/text" widget="multiline" styleId={9} />
    </Box>,
    <Box styleId={11}>
      {Array.from({ length: 9 }, (_, index) => <Text styleId={12 + index} text="" />)}
    </Box>,
  ];
}
