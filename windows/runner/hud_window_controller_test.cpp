#include "hud_window_controller.h"

#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <iostream>
#include <utility>

using flutter::EncodableMap;
using flutter::EncodableValue;

class TestMessenger : public flutter::BinaryMessenger {
 public:
  void Send(const std::string&, const uint8_t* message, size_t size,
            flutter::BinaryReply = nullptr) const override {
    auto call = flutter::StandardMethodCodec::GetInstance().DecodeMethodCall(message, size);
    if (call) events.push_back(call->method_name());
  }

  void SetMessageHandler(const std::string&,
                         flutter::BinaryMessageHandler value) override {
    handler = std::move(value);
  }

  std::string Call(const std::string& method, EncodableValue value = {}) {
    const auto& codec = flutter::StandardMethodCodec::GetInstance();
    flutter::MethodCall<EncodableValue> call(
        method, std::make_unique<EncodableValue>(std::move(value)));
    auto bytes = codec.EncodeMethodCall(call);
    std::string outcome = "no_reply";
    handler(bytes->data(), bytes->size(), [&](const uint8_t* response, size_t size) {
      flutter::MethodResultFunctions<EncodableValue> result(
          [&](const EncodableValue*) { outcome = "ok"; },
          [&](const std::string& code, const std::string&, const EncodableValue*) {
            outcome = code;
          },
          [&]() { outcome = "not_implemented"; });
      if (!codec.DecodeAndProcessResponseEnvelope(response, size, &result)) {
        outcome = "invalid_reply";
      }
    });
    return outcome;
  }

  flutter::BinaryMessageHandler handler;
  mutable std::vector<std::string> events;
};

class HudWindowControllerTest {
 public:
  static bool Keys(const HudWindowController& c, int overlay, int combat, int script) {
    return c.hotkey_ == overlay && c.combat_hotkey_ == combat && c.script_hotkey_ == script;
  }

  static void Key(HudWindowController& c, DWORD vk, WPARAM message) {
    KBDLLHOOKSTRUCT key{};
    key.vkCode = vk;
    HudWindowController::KeyboardProc(HC_ACTION, message,
                                     reinterpret_cast<LPARAM>(&key));
  }

  static void ClearDown(HudWindowController& c) {
    c.key_down_ = c.combat_key_down_ = c.script_key_down_ = false;
  }
};

EncodableValue Keys(int overlay, int combat, int script) {
  return EncodableValue(EncodableMap{
      {EncodableValue("overlay"), EncodableValue(overlay)},
      {EncodableValue("combat"), EncodableValue(combat)},
      {EncodableValue("script"), EncodableValue(script)},
  });
}

int main() {
  int failures = 0;
  auto check = [&](bool ok, const char* message) {
    if (!ok) { std::cerr << message << '\n'; ++failures; }
  };
  HWND window = CreateWindowExW(0, L"STATIC", L"", WS_OVERLAPPED,
                                0, 0, 1, 1, nullptr, nullptr,
                                GetModuleHandle(nullptr), nullptr);
  if (!window) { std::cerr << "CreateWindowEx failed\n"; return 1; }
  TestMessenger messenger;
  {
    HudWindowController controller(window, &messenger);
    check(messenger.Call("initialize") == "ok", "initialize");
    check(HudWindowControllerTest::Keys(controller, VK_F5, VK_F6, VK_F7), "defaults");
        for (int script = VK_F1; script <= VK_F12; ++script) {
      const int overlay = script == VK_F1 ? VK_F2 : VK_F1;
      const int combat = script == VK_F12 ? VK_F11 : VK_F12;
      check(messenger.Call("setHotkeys", Keys(overlay, combat, script)) == "ok",
        "each function key can be script");
      check(HudWindowControllerTest::Keys(controller, overlay, combat, script),
        "each function key configured");
        }
    check(messenger.Call("setHotkeys", Keys(VK_F7, VK_F1, VK_F12)) == "ok", "configure all keys");
    check(HudWindowControllerTest::Keys(controller, VK_F7, VK_F1, VK_F12), "configured keys");

    for (auto value : {Keys(VK_F7, VK_F7, VK_F12), Keys(VK_F7, VK_F1, VK_F7),
                       Keys(VK_F7, VK_F1, VK_F1), Keys(VK_F1 - 1, VK_F1, VK_F12),
                       Keys(VK_F7, VK_F12 + 1, VK_F12), Keys(VK_F7, VK_F1, VK_F12 + 1)}) {
      check(messenger.Call("setHotkeys", std::move(value)) == "invalid_hotkey", "reject invalid keys");
      check(HudWindowControllerTest::Keys(controller, VK_F7, VK_F1, VK_F12), "atomic rejection");
    }
    check(messenger.Call("setHotkey", EncodableValue(VK_F12)) == "invalid_hotkey", "reject script collision");
    check(messenger.Call("setHotkey", EncodableValue(VK_F1)) == "invalid_hotkey", "reject combat collision");
    check(HudWindowControllerTest::Keys(controller, VK_F7, VK_F1, VK_F12), "single-key rejection preserves all");
    check(messenger.Call("setHotkey", EncodableValue(VK_F5)) == "ok", "change overlay only");
    check(HudWindowControllerTest::Keys(controller, VK_F5, VK_F1, VK_F12), "other keys preserved");

    HudWindowControllerTest::ClearDown(controller);
    auto send = [&](DWORD key, WPARAM message) {
      HudWindowControllerTest::Key(controller, key, message);
      MSG msg{};
      while (PeekMessage(&msg, window, WM_APP + 37, WM_APP + 39, PM_REMOVE)) {
        controller.HandleMessage(msg.message, msg.wParam, msg.lParam);
      }
    };
    send(VK_F7, WM_KEYDOWN);  // Former script key is no longer active.
    send(VK_F5, WM_KEYDOWN);
    send(VK_F5, WM_KEYDOWN);
    send(VK_F1, WM_SYSKEYDOWN);
    send(VK_F12, WM_KEYDOWN);
    send(VK_F12, WM_KEYDOWN);
    send(VK_F12, WM_KEYUP);
    send(VK_F12, WM_KEYDOWN);
    check(messenger.events == std::vector<std::string>{"onToggle", "onCombatToggle",
          "onScriptTrigger", "onScriptTrigger"}, "independent edge-triggered events");

    EncodableMap legacy{{EncodableValue("overlay"), EncodableValue(VK_F5)},
                        {EncodableValue("combat"), EncodableValue(VK_F6)}};
    check(messenger.Call("setHotkeys", EncodableValue(legacy)) == "ok", "legacy two-key map");
    check(HudWindowControllerTest::Keys(controller, VK_F5, VK_F6, VK_F7), "legacy defaults script to F7");
    legacy[EncodableValue("overlay")] = EncodableValue(VK_F7);
    check(messenger.Call("setHotkeys", EncodableValue(legacy)) == "invalid_hotkey", "legacy F7 collision rejected");
    check(HudWindowControllerTest::Keys(controller, VK_F5, VK_F6, VK_F7), "legacy collision preserves keys");
    legacy[EncodableValue("overlay")] = EncodableValue(VK_F5);
    legacy[EncodableValue("script")] = EncodableValue("invalid");
    check(messenger.Call("setHotkeys", EncodableValue(legacy)) == "invalid_hotkey", "malformed script rejected");
    check(HudWindowControllerTest::Keys(controller, VK_F5, VK_F6, VK_F7), "malformed map preserves keys");
    check(messenger.Call("dispose") == "ok", "dispose");
  }
  DestroyWindow(window);
  if (!failures) std::cout << "All native controller tests passed.\n";
  return failures ? 1 : 0;
}