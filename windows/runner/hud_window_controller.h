#ifndef RUNNER_HUD_WINDOW_CONTROLLER_H_
#define RUNNER_HUD_WINDOW_CONTROLLER_H_

#include <windows.h>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>
#include <optional>
#include <string>
#include <vector>

// All methods, the low-level hook and the channel run on the window thread.
class HudWindowController {
 public:
  HudWindowController(HWND window, flutter::BinaryMessenger* messenger);
  ~HudWindowController();
  std::optional<LRESULT> HandleMessage(UINT message, WPARAM wparam,
                                       LPARAM lparam);

 private:
  friend class HudWindowControllerTest;
  static LRESULT CALLBACK KeyboardProc(int code, WPARAM wparam, LPARAM lparam);
  bool Initialize(std::string* error);
  bool SetOverlay(bool enabled, std::string* error);
  bool RestoreWindow(std::string* error);
  bool RefreshOverlay(std::string* error);
  bool PresentFrame(const flutter::EncodableValue* value, std::string* error);
  bool DrawFrame(const RECT& bounds, std::string* error);
  bool GetDisplayInfo(flutter::EncodableMap* value, std::string* error);
  bool Dispose(std::string* error);
  void SendEvent(const char* method, const std::string& value);

  static HudWindowController* hook_owner_;
  HWND window_;
  HWND overlay_window_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HHOOK hook_ = nullptr;
  UINT_PTR timer_ = 0;
  int hotkey_ = VK_F5;
  bool key_down_ = false;
  int combat_hotkey_ = VK_F6;
  bool combat_key_down_ = false;
  int script_hotkey_ = VK_F7;
  bool script_key_down_ = false;
  int panel_hotkey_ = 0;
  bool panel_key_down_ = false;
  int mining_hotkey_ = 0;
  bool mining_key_down_ = false;
  UINT_PTR hook_generation_ = 0;
  DWORD post_error_ = ERROR_SUCCESS;
  bool overlay_ = false;
  bool frame_changed_ = false;
  bool saved_ = false;
  RECT overlay_bounds_ = {};
  bool bounds_valid_ = false;
  std::vector<uint8_t> pixels_;
  std::vector<uint8_t> stars_pixels_;
  int stars_width_ = 0;
  int stars_height_ = 0;
  int stars_right_inset_ = 0;
  int stars_top_inset_ = 0;
  struct OverlayLayer {
    std::vector<uint8_t> pixels;
    int width = 0;
    int height = 0;
    double x = 0;
    double y = 0;
  };
  static bool ReadOverlayLayer(const flutter::EncodableValue* value,
                               OverlayLayer* layer);
  OverlayLayer balance_;
  OverlayLayer warnings_;
  int frame_width_ = 0;
  int frame_height_ = 0;
  double frame_x_ = 1.0;
  double frame_y_ = 0.5;
  LONG_PTR saved_style_ = 0;
  LONG_PTR saved_ex_style_ = 0;
  WINDOWPLACEMENT saved_placement_ = {sizeof(WINDOWPLACEMENT)};
  std::string last_status_;
  std::string last_error_;
};

#endif  // RUNNER_HUD_WINDOW_CONTROLLER_H_
