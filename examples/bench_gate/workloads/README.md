# Shared workload inputs

Import `z23cc/nativebit/examples/bench_gate/workloads` from the native benchmark
host. The package contains pure data and does not depend on a UI runtime.

| Workload | View at 2× | Input |
| --- | --- | --- |
| W3 | 1080×700 pt. A 1080×42 multiline managed editor followed by a list of the latest 8 append rows and a final diagnostic row. Both use a white 12 pt log label per 20 pt row and a 14 pt editor. | 120 frames at 16 ms. Call `w3_input(frame, append, replace)` on the host before sending its returned key. It emits 8 append chunks with trailing newlines and 4 replace revisions through callbacks. Display the latest 8 append rows without their newlines and the last replace revision. |
| W5 | 2560×1440 pt. One 2560×48 single-line managed field at the top. Font 14 pt. `W5Seed` is the workbench search seed. | 15 warmup keys then 60 timed keys. Call `w5_input(index)` and `w5_sequence(index)` with a combined zero-based index. |
| W6 | 1080×700 pt. A 1080×80 multiline managed editor above the W2 list, whose viewport is now 620 pt. | Focus the editor, send one marked edit `zhongwen` with key code 45 and unmodified `z`, selection (8, 0), then 60 timed calls to `w6_scroll(frame)`. No further keys during the scroll. |

The W3 and W6 editors start with `EditorSeed`. Field text is RGB (241, 245, 249).
Elm `text_input` has a box and an inner text node. Signal and TSX mirror this
with a wrapper box and a managed text node. Multiline wrappers stretch their
text horizontally. The single-line wrapper is a horizontal row with vertically
centered text. Clip each field at the wrapper. W6 list rows retain W2 style,
overscan (8), stride (4) and 100,000 total rows. W6 uses a three-node row: the fixed-height row box
contains a horizontal box (centred items, flex grow 1, gap 8), then the label.
W3 uses nine direct text children in its log box.

Field focus is established by Tab in an untimed setup frame. This leaves the
caret at the end of the common seed. W6 applies the marked edit in a second
untimed input frame, before its first scroll.
