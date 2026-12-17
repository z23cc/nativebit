import { Box, Field, VirtualList } from "@nativebit/tsx";

// The mount root is the screen's root box. Rows are the host's data: it sets
// the synthetic count.
export default function W6() {
  return [
    <Box key="bench/editor" styleId={8}>
      <Field<"bench_edit"> form="editor" pointer="/text" widget="multiline" styleId={9} />
    </Box>,
    <VirtualList key="bench/list" id="bench_rows" rowHeight={20} viewportHeight={620}
      rowTemplate={{ label: { kind: "text", field: "Row", styleId: 4 } }} />,
  ];
}
