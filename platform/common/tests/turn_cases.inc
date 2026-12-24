// The pictures of the turn tests of every host, one step a line. `turn_pixels.h` includes this and
// `bench/web/verify.mjs` reads it, so keep to one call with plain numbers on a line.
//
// A case is drawn in a window of 96 x 96 as it is and turned about the middle. Lengths are pixels, a
// colour is 0xAABBGGRR.
//
// CASE(name)
// BOX(x, y, w, h, radius, fill, border width, border, shadow, blur, dx, dy)
// CLIP(x, y, w, h, radius) and TURN(degrees, skew x in degrees, about x, about y, clip x, y, w, h),
//   until POP(0). The skew comes first. The clip of a turn is in its own flat pixels.
// GRADIENT(x, y, w, h, radius, from, to) from left to right
// LINE(x0, y0, x1, y1, width, colour, round ends)
// ICON(x, y, w, h, colour) with ink all over
// PICTURE(x, y, w, h, radius): red and green over blue and yellow, 16 x 16 pixels

CASE("boxes")
BOX(14, 20, 40, 24, 0, 0xFF2040C0, 0, 0, 0, 0, 0, 0)
BOX(36, 34, 44, 40, 12, 0xFF30B040, 3, 0xFF000000, 0, 0, 0, 0)
BOX(18.5, 50.25, 30, 25.5, 6, 0x80C02020, 1.5, 0xFF600060, 0, 0, 0, 0)

CASE("thin")
BOX(20, 24, 56, 1, 0, 0xFF000000, 0, 0, 0, 0, 0, 0)
BOX(20, 28, 1, 44, 0, 0xFF000000, 0, 0, 0, 0, 0, 0)
BOX(28, 32, 44, 36, 8, 0, 1, 0xFF0000C0, 0, 0, 0, 0)
LINE(30, 40, 70, 40, 1, 0xFF000000, 0)

CASE("shadows")
BOX(26, 26, 40, 30, 8, 0xFFFFFFFF, 0, 0, 0xA0000000, 4, 3, 6)
BOX(34, 62, 30, 10, 0, 0xFFC0C0C0, 0, 0, 0xFFC04000, 0, 5, 3)

CASE("clips")
CLIP(20, 18, 56, 60, 0)
BOX(10, 10, 30, 76, 0, 0xFF2040C0, 0, 0, 0, 0, 0, 0)
CLIP(30, 26, 50, 40, 16)
BOX(0, 0, 96, 96, 0, 0xFF30B040, 0, 0, 0, 0, 0, 0)
CLIP(200, 200, 10, 10, 0)
CLIP(-50, 20, 100, 100, 5)
BOX(0, 0, 96, 96, 0, 0xFF000000, 0, 0, 0, 0, 0, 0)
POP(0)
POP(0)
CLIP(-300, 40, 360, 300, 0)
BOX(0, 0, 96, 96, 0, 0xFF0000C0, 0, 0, 0, 0, 0, 0)
POP(0)
POP(0)
BOX(24, 70, 60, 6, 3, 0xFF802080, 0, 0, 0, 0, 0, 0)
POP(0)
BOX(70, 14, 10, 10, 0, 0xFF000000, 0, 0, 0, 0, 0, 0)

CASE("groups in a group")
CLIP(16, 16, 60, 64, 10)
BOX(0, 0, 96, 96, 0, 0xFFE0E0E0, 0, 0, 0, 0, 0, 0)
TURN(45, 0, 48, 48, 20, 30, 80, 34)
BOX(0, 0, 96, 96, 0, 0xFF2040C0, 0, 0, 0, 0, 0, 0)
CLIP(26, 34, 30, 26, 8)
TURN(-20, 15, 40, 48, -1000, -1000, 2000, 2000)
BOX(30, 40, 60, 12, 4, 0xFF30B040, 2, 0xFF000000, 0, 0, 0, 0)
BOX(36, 20, 6, 60, 0, 0xFFFFFFFF, 0, 0, 0, 0, 0, 0)
POP(0)
BOX(50, 30, 4, 40, 0, 0xFF0000C0, 0, 0, 0, 0, 0, 0)
POP(0)
BOX(60, 40, 12, 12, 6, 0xFFFFFFFF, 0, 0, 0, 0, 0, 0)
POP(0)
BOX(20, 66, 20, 8, 0, 0xFFC02020, 0, 0, 0, 0, 0, 0)
POP(0)

CASE("lines")
LINE(20, 24, 76, 30, 6, 0xFF2040C0, 0)
LINE(24, 44, 70, 60, 9, 0xFF30B040, 1)
LINE(60, 36, 62, 78, 2, 0xFF0000C0, 0)

CASE("pictures")
PICTURE(16, 18, 32, 32, 0)
PICTURE(52, 20, 24, 40, 9)
ICON(20, 58, 24, 16, 0xFF2040C0)
GRADIENT(50, 64, 28, 14, 5, 0xFF0000FF, 0xFFFF0000)
