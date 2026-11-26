#ifndef RUNNER_WINDOW_BOUNDS_H_
#define RUNNER_WINDOW_BOUNDS_H_

#include <windows.h>

#include <algorithm>

// Both rectangles use physical pixels in virtual-screen coordinates.
inline RECT FitWindowToWorkArea(const RECT& desired, const RECT& work) {
  const LONG width = std::min(desired.right - desired.left,
                              work.right - work.left);
  const LONG height = std::min(desired.bottom - desired.top,
                               work.bottom - work.top);
  const LONG left = std::clamp(desired.left, work.left, work.right - width);
  const LONG top = std::clamp(desired.top, work.top, work.bottom - height);
  return {left, top, left + width, top + height};
}

inline void ApplyPortraitTrackLimits(MINMAXINFO& limits, UINT dpi,
                                     const RECT* work) {
  const LONG min_width = MulDiv(380, dpi, USER_DEFAULT_SCREEN_DPI);
  const LONG max_width = MulDiv(500, dpi, USER_DEFAULT_SCREEN_DPI);
  const LONG min_height = MulDiv(500, dpi, USER_DEFAULT_SCREEN_DPI);
  limits.ptMinTrackSize.x =
      work ? std::min(min_width, work->right - work->left) : min_width;
  limits.ptMaxTrackSize.x =
      work ? std::min(max_width, work->right - work->left) : max_width;
  limits.ptMinTrackSize.y =
      work ? std::min(min_height, work->bottom - work->top) : min_height;
}

#endif  // RUNNER_WINDOW_BOUNDS_H_
