#ifndef RUNNER_HOTKEY_STATE_H_
#define RUNNER_HOTKEY_STATE_H_

#include <windows.h>

// F7 is exclusively reserved for the fixed script trigger.
inline bool IsConfigurableHotkey(int key) {
  return key >= VK_F1 && key <= VK_F12 && key != VK_F7;
}

// Returns true only for the transition from released to pressed.
inline bool UpdateHotkeyState(WPARAM message, bool* down) {
  if (message == WM_KEYUP || message == WM_SYSKEYUP) {
    *down = false;
  } else if ((message == WM_KEYDOWN || message == WM_SYSKEYDOWN) && !*down) {
    *down = true;
    return true;
  }
  return false;
}

#endif  // RUNNER_HOTKEY_STATE_H_