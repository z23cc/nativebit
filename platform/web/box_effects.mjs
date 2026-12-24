// Optional startApp hook. One transparent layer per renderer, reused across sibling groups.
export function boxEffects(makeCanvas) {
  let layer;
  return {
    begin(width, height) {
      if (!layer) layer = makeCanvas(width, height);
      else if (layer.width !== width || layer.height !== height) {
        layer.width = width;
        layer.height = height;
      }
      const ctx = layer.getContext("2d");
      if (!ctx || ctx.isContextLost?.()) return null;
      if (ctx.reset) ctx.reset();
      else layer.width = width;
      return ctx;
    },
    end(output, ctx, [x, y, w, h, left, top, right, bottom, opacity]) {
      ctx.globalCompositeOperation = "destination-in";
      function mask(ax, ay, bx, by, size, start, end) {
        if (!start && !end) return;
        const gradient = ctx.createLinearGradient(ax, ay, bx, by);
        if (start) gradient.addColorStop(0, "transparent");
        gradient.addColorStop(start / size, "black");
        gradient.addColorStop(1 - end / size, "black");
        if (end) gradient.addColorStop(1, "transparent");
        ctx.fillStyle = gradient;
        ctx.fillRect(x, y, w, h);
      }
      mask(x, y, x + w, y, w, left, right);
      mask(x, y, x, y + h, h, top, bottom);
      if (ctx.isContextLost?.()) throw new DOMException("Lost group", "InvalidStateError");
      output.save();
      output.globalAlpha = opacity;
      output.drawImage(layer, 0, 0);
      output.restore();
    },
  };
}
