import { Box, Keymap, Text, createSignal } from "@nativebit/tsx";

// W8: a 20×50 grid of text cells. Each `write` (F1 from the host) changes the
// next cell in row-major order, the same sequence as the Elm and Signal
// versions: write `i` sets cell `i % 1000` to `1000 + i`.
const rows = 20;
const columns = 50;

export default function W8() {
  const cells = Array.from({ length: rows * columns }, (_, i) => createSignal(String(i)));
  let writes = 0;
  const write = () => {
    const i = writes++;
    cells[i % cells.length]![1](String(1000 + i));
  };
  return [
    <Keymap bindings={{ F1: "write" }} onAction={write} />,
    <Box styleId={1}>
      {Array.from({ length: rows }, (_, row) => (
        <Box styleId={2}>
          {Array.from({ length: columns }, (_, column) => (
            <Text styleId={3} text={cells[row * columns + column]![0]} />
          ))}
        </Box>
      ))}
    </Box>,
  ];
}
