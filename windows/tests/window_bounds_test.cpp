#include <windows.h>

#include <cstdio>

#include "../runner/window_bounds.h"

bool CheckRect(const char* name, const RECT& actual, const RECT& expected) {
  if (actual.left == expected.left && actual.top == expected.top &&
      actual.right == expected.right && actual.bottom == expected.bottom) {
    return true;
  }
  std::fprintf(stderr,
               "%s: got (%ld, %ld, %ld, %ld), expected (%ld, %ld, %ld, %ld)\n",
               name, actual.left, actual.top, actual.right, actual.bottom,
               expected.left, expected.top, expected.right, expected.bottom);
  return false;
}

int main() {
  const RECT normal = {10, 10, 470, 690};
  if (!CheckRect("100 percent startup",
                 FitWindowToWorkArea(normal, {0, 0, 1920, 1040}), normal)) {
    return 1;
  }
  if (!CheckRect("150 percent startup on a short display",
                 FitWindowToWorkArea({15, 15, 705, 1035}, {0, 0, 1366, 728}),
                 {15, 0, 705, 728})) {
    return 2;
  }
  if (!CheckRect("DPI change to a monitor left of the primary",
                 FitWindowToWorkArea({-400, 100, 290, 1120}, {-1280, 0, 0, 984}),
                 {-690, 0, 0, 984})) {
    return 3;
  }
  const RECT limited_work_area = {0, 30, 740, 720};
  MINMAXINFO limits{};
  ApplyPortraitTrackLimits(limits, 192, &limited_work_area);
  if (limits.ptMinTrackSize.x != 740 || limits.ptMaxTrackSize.x != 740 ||
      limits.ptMinTrackSize.y != 690) {
    std::fputs("200 percent tracking exceeded the available work area.\n",
               stderr);
    return 4;
  }
  ApplyPortraitTrackLimits(limits, 96, nullptr);
  if (limits.ptMinTrackSize.x != 380 || limits.ptMaxTrackSize.x != 500 ||
      limits.ptMinTrackSize.y != 500) {
    std::fputs("Tracking without monitor information lost the default limits.\n",
               stderr);
    return 5;
  }
  return 0;
}
