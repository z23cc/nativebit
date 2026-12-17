import { Box, VirtualList } from "@nativebit/tsx";

// W2: 100,000 rows labelled `Row <index>`. The host sets the synthetic row
// count and scrolls the list itself, by the key below: no frame enters script.
export default function W2() {
  return (
    <Box styleId={1}>
      <VirtualList key="bench/list" id="bench_rows" rowHeight={20} viewportHeight={700}
        rowTemplate={{ label: { kind: "text", field: "Row", styleId: 4 } }} />
    </Box>
  );
}
