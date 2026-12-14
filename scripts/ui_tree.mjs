/** Reads accepted NBAX state in canvas-relative logical pixels. */
export async function readTree(page) {
  return page.evaluate(async () => {
    const mirror = document.querySelector("#mirror");
    if (!mirror || !document.querySelector("#app")) {
      throw new Error("NativeBit UI tree requires #app and #mirror");
    }
    const { readMirrorTree } = await import("/js/nb_aria_mirror.mjs");
    const tree = readMirrorTree(mirror);
    if (!tree) throw new Error("NativeBit UI tree has no accepted snapshot");
    return tree;
  });
}
