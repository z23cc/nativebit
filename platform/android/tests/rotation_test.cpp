#include "rotation.h"

#include <cassert>

using namespace nb;

static void check(Rect logical, const Rect (&expected)[4]) {
  constexpr int width = 11, height = 7;
  for (unsigned turns = 0; turns < 4; ++turns) {
    const Rect r = rotate(logical, width, height, turns);
    const Rect e = expected[turns];
    assert(r.x == e.x && r.y == e.y && r.w == e.w && r.h == e.h);
    const Rect back = unrotate(r, width, height, turns);
    assert(back.x == logical.x && back.y == logical.y &&
           back.w == logical.w && back.h == logical.h);
  }
}

int main() {
  check({0, 0, 1, 1}, {{0, 0, 1, 1}, {6, 0, 1, 1}, {10, 6, 1, 1}, {0, 10, 1, 1}});
  check({10, 0, 1, 1}, {{10, 0, 1, 1}, {6, 10, 1, 1}, {0, 6, 1, 1}, {0, 0, 1, 1}});
  check({10, 6, 1, 1}, {{10, 6, 1, 1}, {0, 10, 1, 1}, {0, 0, 1, 1}, {6, 0, 1, 1}});
  check({0, 6, 1, 1}, {{0, 6, 1, 1}, {0, 0, 1, 1}, {10, 0, 1, 1}, {6, 10, 1, 1}});
  check({2, 1, 4, 3}, {{2, 1, 4, 3}, {3, 2, 3, 4}, {5, 3, 4, 3}, {1, 5, 3, 4}});
}
