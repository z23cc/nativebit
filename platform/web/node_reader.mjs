// The browser side of `@web_core.node_reader` (docs/images.md). Pass `startApp` a `setup` that returns
// `connectNodeReader(context)`, or spreads its imports into those it returns.
import { packBytesU16 } from "./js/nb_wire.mjs";

// Read from a copy: a browser may stop using the GPU for a canvas that is read, and the window
// draws on this one.
function read(drawn) {
  const copy = new OffscreenCanvas(drawn.width, drawn.height).getContext("2d", { willReadFrequently: true });
  if (!copy) return null;
  copy.drawImage(drawn, 0, 0);
  const { data } = copy.getImageData(0, 0, drawn.width, drawn.height);
  return copy.isContextLost?.() ? null : data;
}

export function connectNodeReader({ renderer }) {
  return { imports: {
    nb_capture(...packets) {
      const pixels = renderer.capture(...packets, read);
      return pixels ? packBytesU16(pixels) : "";
    },
  } };
}
