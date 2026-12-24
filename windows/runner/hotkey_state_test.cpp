#include "hotkey_state.h"

#include <iostream>

int main() {
  int failures = 0;
  auto check = [&failures](bool condition, const char* message) {
    if (!condition) {
      std::cerr << message << '\n';
      ++failures;
    }
  };

  for (int key = VK_F1; key <= VK_F12; ++key) {
    check(IsConfigurableHotkey(key) == (key != VK_F7), "function key validation");
  }
  check(!IsConfigurableHotkey(VK_F1 - 1), "reject key below F1");
  check(!IsConfigurableHotkey(VK_F12 + 1), "reject key above F12");

  bool down = false;
  check(UpdateHotkeyState(WM_KEYDOWN, &down) && down, "first keydown triggers");
  check(!UpdateHotkeyState(WM_KEYDOWN, &down) && down, "repeat does not trigger");
  check(!UpdateHotkeyState(WM_SYSKEYDOWN, &down) && down, "system repeat does not trigger");
  check(!UpdateHotkeyState(WM_KEYUP, &down) && !down, "keyup resets");
  check(UpdateHotkeyState(WM_SYSKEYDOWN, &down) && down, "system keydown triggers");
  check(!UpdateHotkeyState(WM_SYSKEYUP, &down) && !down, "system keyup resets");
  check(!UpdateHotkeyState(WM_CHAR, &down) && !down, "other messages ignored");
  check(UpdateHotkeyState(WM_KEYDOWN, &down), "next press triggers");
  down = true;  // A key already held when the hook starts must not trigger.
  check(!UpdateHotkeyState(WM_KEYDOWN, &down), "held key repeat ignored");
  check(!UpdateHotkeyState(WM_KEYUP, &down) && !down, "held key released");
  check(UpdateHotkeyState(WM_KEYDOWN, &down), "new press after held key triggers");

  if (failures == 0) std::cout << "All native hotkey state tests passed.\n";
  return failures == 0 ? 0 : 1;
}