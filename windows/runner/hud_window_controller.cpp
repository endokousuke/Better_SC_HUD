#include "hud_window_controller.h"
#include "hotkey_state.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <utility>

namespace {
constexpr UINT kToggleMessage = WM_APP + 37;
constexpr UINT kCombatToggleMessage = WM_APP + 38;
constexpr UINT kScriptTriggerMessage = WM_APP + 39;
constexpr UINT kPanelToggleMessage = WM_APP + 40;
constexpr UINT kMiningToggleMessage = WM_APP + 41;
constexpr UINT_PTR kTimerId = 0x5343;
constexpr UINT kRefreshMs = 500;
constexpr wchar_t kOverlayClass[] = L"ScBetterHudOverlay";

bool ValidHotkeys(int overlay, int combat, int script, int panel, int mining) {
  auto valid = [](int key) { return key >= VK_F1 && key <= VK_F12; };
  return valid(overlay) && valid(combat) && valid(script) &&
         overlay != combat && overlay != script && combat != script &&
         (panel == 0 || (valid(panel) && panel != overlay &&
                         panel != combat && panel != script)) &&
         (mining == 0 || (valid(mining) && mining != overlay &&
                          mining != combat && mining != script && mining != panel));
}

LRESULT CALLBACK OverlayProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCHITTEST) return HTTRANSPARENT;
  if (message == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
  return DefWindowProc(hwnd, message, wparam, lparam);
}

bool RegisterOverlayClass() {
  WNDCLASSW cls{};
  cls.lpfnWndProc = OverlayProc;
  cls.hInstance = GetModuleHandle(nullptr);
  cls.lpszClassName = kOverlayClass;
  if (RegisterClassW(&cls)) return true;
  return GetLastError() == ERROR_CLASS_ALREADY_EXISTS;
}
std::string WinError(const char* action) {
  return std::string(action) + " (Win32 error " +
         std::to_string(GetLastError()) + ")";
}

bool SetLong(HWND window, int index, LONG_PTR value, std::string* error) {
  SetLastError(ERROR_SUCCESS);
  if (!SetWindowLongPtr(window, index, value) && GetLastError() != 0) {
    *error = WinError("SetWindowLongPtr failed");
    return false;
  }
  return true;
}

BOOL CALLBACK FindGameWindow(HWND window, LPARAM data) {
  if (!IsWindowVisible(window) || GetWindow(window, GW_OWNER) ||
      IsIconic(window) || GetWindowTextLengthW(window) == 0 ||
      (GetWindowLongPtr(window, GWL_EXSTYLE) & WS_EX_TOOLWINDOW)) {
    return TRUE;
  }
  DWORD pid = 0;
  GetWindowThreadProcessId(window, &pid);
  HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
  if (!process) return TRUE;
  wchar_t path[32768];
  DWORD size = static_cast<DWORD>(sizeof(path) / sizeof(path[0]));
  bool match = false;
  if (QueryFullProcessImageNameW(process, 0, path, &size)) {
    std::wstring name(path, size);
    auto separator = name.find_last_of(L"\\/");
    if (separator != std::wstring::npos) name.erase(0, separator + 1);
    match = _wcsicmp(name.c_str(), L"StarCitizen.exe") == 0;
  }
  CloseHandle(process);
  if (!match) return TRUE;
  *reinterpret_cast<HWND*>(data) = window;
  return FALSE;
}

HWND FindGame() {
  HWND game = nullptr;
  EnumWindows(FindGameWindow, reinterpret_cast<LPARAM>(&game));
  return game;
}
}  // namespace

HudWindowController* HudWindowController::hook_owner_ = nullptr;

HudWindowController::HudWindowController(HWND window,
                                         flutter::BinaryMessenger* messenger)
    : window_(window),
      channel_(std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "sc_better_hud/window",
          &flutter::StandardMethodCodec::GetInstance())) {
  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) {
        std::string error;
        if (call.method_name() == "initialize") {
          if (!Initialize(&error)) return result->Error("initialize_failed", error);
        } else if (call.method_name() == "getDisplayInfo") {
          if (!hook_) return result->Error("not_initialized", "Call initialize first");
          flutter::EncodableMap info;
          if (!GetDisplayInfo(&info, &error)) return result->Error("display_failed", error);
          return result->Success(flutter::EncodableValue(info));
        } else if (call.method_name() == "presentFrame") {
          if (!hook_) return result->Error("not_initialized", "Call initialize first");
          if (!PresentFrame(call.arguments(), &error)) return result->Error("frame_failed", error);
        } else if (call.method_name() == "setOverlay") {
          const auto* arg = call.arguments();
          const auto* value = arg ? std::get_if<bool>(arg) : nullptr;
          if (!value) return result->Error("invalid_argument", "Expected a bool");
          if (!SetOverlay(*value, &error)) return result->Error("overlay_failed", error);
        } else if (call.method_name() == "setHotkey") {
          const auto* arg = call.arguments();
          const auto* value = arg ? std::get_if<int32_t>(arg) : nullptr;
          if (!hook_) return result->Error("not_initialized", "Call initialize first");
          if (!value || !ValidHotkeys(*value, combat_hotkey_, script_hotkey_,
                                     panel_hotkey_, mining_hotkey_)) {
            return result->Error("invalid_hotkey", "Keys must be distinct F1 through F12");
          }
          hotkey_ = *value;
          key_down_ = (GetAsyncKeyState(hotkey_) & 0x8000) != 0;
        } else if (call.method_name() == "setHotkeys") {
          if (!hook_) return result->Error("not_initialized", "Call initialize first");
          const auto* arg = call.arguments();
          const auto* map = arg ? std::get_if<flutter::EncodableMap>(arg) : nullptr;
          if (!map) return result->Error("invalid_hotkey", "Expected a key map");
          auto overlay = map->find(flutter::EncodableValue("overlay"));
          auto combat = map->find(flutter::EncodableValue("combat"));
          auto script = map->find(flutter::EncodableValue("script"));
          auto panel = map->find(flutter::EncodableValue("panel"));
          auto mining = map->find(flutter::EncodableValue("mining"));
          const auto* a = overlay == map->end() ? nullptr : std::get_if<int32_t>(&overlay->second);
          const auto* b = combat == map->end() ? nullptr : std::get_if<int32_t>(&combat->second);
          const int32_t default_script = VK_F7;
          const auto* c = script == map->end() ? &default_script : std::get_if<int32_t>(&script->second);
          const int32_t no_panel = 0;
          const auto* d = panel == map->end() ? &no_panel : std::get_if<int32_t>(&panel->second);
          const auto* e = mining == map->end() ? &no_panel : std::get_if<int32_t>(&mining->second);
          if (!a || !b || !c || !d || !e || (panel != map->end() && *d == 0) ||
              (mining != map->end() && *e == 0) ||
              !ValidHotkeys(*a, *b, *c, *d, *e)) {
            return result->Error("invalid_hotkey", "Keys must be distinct F1 through F12");
          }
          hotkey_ = *a;
          combat_hotkey_ = *b;
          script_hotkey_ = *c;
          panel_hotkey_ = *d;
          mining_hotkey_ = *e;
          key_down_ = (GetAsyncKeyState(hotkey_) & 0x8000) != 0;
          combat_key_down_ = (GetAsyncKeyState(combat_hotkey_) & 0x8000) != 0;
          script_key_down_ = (GetAsyncKeyState(script_hotkey_) & 0x8000) != 0;
          panel_key_down_ = panel_hotkey_ != 0 && (GetAsyncKeyState(panel_hotkey_) & 0x8000) != 0;
          mining_key_down_ = mining_hotkey_ != 0 && (GetAsyncKeyState(mining_hotkey_) & 0x8000) != 0;
        } else if (call.method_name() == "dispose") {
          if (!Dispose(&error)) return result->Error("dispose_failed", error);
        } else {
          return result->NotImplemented();
        }
        result->Success();
      });
}

HudWindowController::~HudWindowController() {
  channel_->SetMethodCallHandler(nullptr);
  std::string ignored;
  Dispose(&ignored);
  // Never leave the hook callback pointing at a destroyed object.
  if (timer_) KillTimer(window_, timer_);
  if (hook_) UnhookWindowsHookEx(hook_);
  if (hook_owner_ == this) hook_owner_ = nullptr;
  if (overlay_window_) DestroyWindow(overlay_window_);
}

bool HudWindowController::Initialize(std::string* error) {
  if (hook_) return true;
  if (hook_owner_) {
    *error = "A keyboard hook is already owned by another HUD window";
    return false;
  }
  key_down_ = (GetAsyncKeyState(hotkey_) & 0x8000) != 0;
  combat_key_down_ = (GetAsyncKeyState(combat_hotkey_) & 0x8000) != 0;
  script_key_down_ = (GetAsyncKeyState(script_hotkey_) & 0x8000) != 0;
  panel_key_down_ = panel_hotkey_ != 0 && (GetAsyncKeyState(panel_hotkey_) & 0x8000) != 0;
  mining_key_down_ = mining_hotkey_ != 0 && (GetAsyncKeyState(mining_hotkey_) & 0x8000) != 0;
  ++hook_generation_;
  hook_owner_ = this;
  hook_ = SetWindowsHookExW(WH_KEYBOARD_LL, KeyboardProc,
                            GetModuleHandle(nullptr), 0);
  if (!hook_) {
    *error = WinError("SetWindowsHookEx failed");
    hook_owner_ = nullptr;
    return false;
  }
  timer_ = SetTimer(window_, kTimerId, kRefreshMs, nullptr);
  if (!timer_) {
    *error = WinError("SetTimer failed");
    UnhookWindowsHookEx(hook_);
    hook_ = nullptr;
    hook_owner_ = nullptr;
    return false;
  }
  return true;
}

LRESULT CALLBACK HudWindowController::KeyboardProc(int code, WPARAM wparam,
                                                    LPARAM lparam) {
  auto* self = hook_owner_;
  if (code == HC_ACTION && self) {
    const auto* key = reinterpret_cast<const KBDLLHOOKSTRUCT*>(lparam);
    const bool overlay_key = key->vkCode == static_cast<DWORD>(self->hotkey_);
    const bool combat_key = key->vkCode == static_cast<DWORD>(self->combat_hotkey_);
    const bool script_key = key->vkCode == static_cast<DWORD>(self->script_hotkey_);
    const bool panel_key = self->panel_hotkey_ != 0 &&
        key->vkCode == static_cast<DWORD>(self->panel_hotkey_);
    const bool mining_key = self->mining_hotkey_ != 0 &&
        key->vkCode == static_cast<DWORD>(self->mining_hotkey_);
    if (overlay_key || combat_key || script_key || panel_key || mining_key) {
      bool& down = overlay_key ? self->key_down_ :
                   combat_key ? self->combat_key_down_ :
                   script_key ? self->script_key_down_ :
                   panel_key ? self->panel_key_down_ : self->mining_key_down_;
      if (UpdateHotkeyState(wparam, &down)) {
        const UINT message = overlay_key ? kToggleMessage :
                             combat_key ? kCombatToggleMessage :
                             script_key ? kScriptTriggerMessage :
                             panel_key ? kPanelToggleMessage : kMiningToggleMessage;
        if (!PostMessage(self->window_, message,
                         (script_key || panel_key || mining_key) ? self->hook_generation_ : 0, 0)) {
          self->post_error_ = GetLastError();
          if (self->post_error_ == ERROR_SUCCESS) self->post_error_ = ERROR_GEN_FAILURE;
        }
      }
    }
  }
  return CallNextHookEx(nullptr, code, wparam, lparam);
}

bool HudWindowController::SetOverlay(bool enabled, std::string* error) {
  if (!hook_) {
    *error = "Call initialize first";
    return false;
  }
  if (enabled == overlay_) return true;
  if (!enabled) return RestoreWindow(error);

  BOOL composition = FALSE;
  HRESULT hr = DwmIsCompositionEnabled(&composition);
  if (FAILED(hr) || !composition) {
    *error = "Desktop composition is unavailable; overlay cannot be enabled";
    return false;
  }
  if (!RegisterOverlayClass()) {
    *error = WinError("Registering overlay window failed");
    return false;
  }
  overlay_window_ = CreateWindowExW(
      WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
      kOverlayClass, L"", WS_POPUP, 0, 0, 1, 1, nullptr, nullptr,
      GetModuleHandle(nullptr), nullptr);
  if (!overlay_window_) {
    *error = WinError("Creating overlay window failed");
    return false;
  }
  saved_style_ = GetWindowLongPtr(window_, GWL_STYLE);
  saved_ex_style_ = GetWindowLongPtr(window_, GWL_EXSTYLE);
  saved_placement_.length = sizeof(saved_placement_);
  if (!GetWindowPlacement(window_, &saved_placement_)) {
    *error = WinError("GetWindowPlacement failed");
    DestroyWindow(overlay_window_);
    overlay_window_ = nullptr;
    return false;
  }
  saved_ = true;
  overlay_ = true;
  frame_changed_ = true;
  ShowWindow(window_, SW_HIDE);
  if (!RefreshOverlay(error)) {
    std::string rollback;
    if (!RestoreWindow(&rollback)) *error += "; rollback failed: " + rollback;
    return false;
  }
  return true;
}

bool HudWindowController::RestoreWindow(std::string* error) {
  if (overlay_window_) {
    DestroyWindow(overlay_window_);
    overlay_window_ = nullptr;
  }
  overlay_ = false;
  bounds_valid_ = false;
  pixels_.clear();
  stars_pixels_.clear();
  stars_width_ = 0;
  stars_height_ = 0;
  balance_ = {};
  warnings_ = {};
  frame_width_ = 0;
  frame_height_ = 0;
  if (!saved_) {
    overlay_ = false;
    return true;
  }
  ShowWindow(window_, SW_HIDE);
  bool ok = true;
  std::string current;
  if (!SetLong(window_, GWL_STYLE, saved_style_, &current)) ok = false;
  if (!SetLong(window_, GWL_EXSTYLE, saved_ex_style_, &current)) ok = false;
  if (!SetWindowPos(window_, (saved_ex_style_ & WS_EX_TOPMOST) ? HWND_TOPMOST : HWND_NOTOPMOST,
                    0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE |
                    SWP_NOACTIVATE | SWP_FRAMECHANGED)) {
    current = WinError("Restoring window frame failed");
    ok = false;
  }
  WINDOWPLACEMENT placement = saved_placement_;
  placement.showCmd = SW_HIDE;
  if (!SetWindowPlacement(window_, &placement)) {
    current = WinError("SetWindowPlacement failed");
    ok = false;
  }
  if (!ok) {
    *error = current;
    return false;
  }
  overlay_ = false;
  saved_ = false;
  last_status_.clear();
  last_error_.clear();
  if (saved_placement_.showCmd == SW_SHOWMAXIMIZED) {
    ShowWindow(window_, SW_SHOWMAXIMIZED);
  } else if (saved_placement_.showCmd == SW_SHOWMINIMIZED ||
             saved_placement_.showCmd == SW_MINIMIZE ||
             saved_placement_.showCmd == SW_SHOWMINNOACTIVE) {
    ShowWindow(window_, SW_SHOWMINNOACTIVE);
  } else if (saved_placement_.showCmd != SW_HIDE) {
    ShowWindow(window_, SW_SHOWNOACTIVATE);
  }
  return true;
}

bool HudWindowController::RefreshOverlay(std::string* error) {
  HWND game = FindGame();
  HWND foreground = GetForegroundWindow();
  bool active = game && (foreground == game ||
      (foreground && GetAncestor(foreground, GA_ROOTOWNER) == game));
  std::string status = !game ? "game_not_found" :
                       !active ? "game_not_focused" : "visible";
  HMONITOR monitor = game ? MonitorFromWindow(game, MONITOR_DEFAULTTOPRIMARY) :
      MonitorFromWindow(window_, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO info = {sizeof(info)};
  if (!GetMonitorInfo(monitor, &info)) {
    *error = WinError("GetMonitorInfo failed");
    return false;
  }
  if (!active) ShowWindow(overlay_window_, SW_HIDE);
  const RECT& r = info.rcMonitor;
  if (!bounds_valid_ || !EqualRect(&r, &overlay_bounds_)) {
    if (!DrawFrame(r, error)) return false;
    overlay_bounds_ = r;
    bounds_valid_ = true;
  }
  if (active && !IsWindowVisible(overlay_window_)) {
    if (!SetWindowPos(overlay_window_, HWND_TOPMOST, 0, 0, 0, 0,
                      SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW)) {
      *error = WinError("Showing overlay failed");
      return false;
    }
  }
  frame_changed_ = false;
  if (status != last_status_) {
    last_status_ = status;
    SendEvent("onStatus", status);
  }
  return true;
}

  bool HudWindowController::GetDisplayInfo(flutter::EncodableMap* value, std::string* error) {
    HWND game = FindGame();
    HMONITOR monitor = game ? MonitorFromWindow(game, MONITOR_DEFAULTTOPRIMARY)
                            : MonitorFromWindow(window_, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFO info = {sizeof(info)};
    if (!GetMonitorInfo(monitor, &info)) {
      *error = WinError("GetMonitorInfo failed");
      return false;
    }
    const RECT& r = info.rcMonitor;
    auto put = [value](const char* key, flutter::EncodableValue v) {
      value->emplace(flutter::EncodableValue(key), std::move(v));
    };
    put("left", flutter::EncodableValue(static_cast<int32_t>(r.left)));
    put("top", flutter::EncodableValue(static_cast<int32_t>(r.top)));
    put("width", flutter::EncodableValue(static_cast<int32_t>(r.right - r.left)));
    put("height", flutter::EncodableValue(static_cast<int32_t>(r.bottom - r.top)));
    put("dpi", flutter::EncodableValue(static_cast<int32_t>(FlutterDesktopGetDpiForMonitor(monitor))));
    put("gameFound", flutter::EncodableValue(game != nullptr));
    return true;
  }

bool HudWindowController::ReadOverlayLayer(
    const flutter::EncodableValue* value, OverlayLayer* layer) {
  if (!value) return true;
  const auto* map = std::get_if<flutter::EncodableMap>(value);
  if (!map) return false;
  auto field = [map](const char* key) -> const flutter::EncodableValue* {
    auto it = map->find(flutter::EncodableValue(key));
    return it == map->end() ? nullptr : &it->second;
  };
  const auto* pixels = std::get_if<std::vector<uint8_t>>(field("pixels"));
  const auto* width = std::get_if<int32_t>(field("width"));
  const auto* height = std::get_if<int32_t>(field("height"));
  const auto* x = std::get_if<double>(field("x"));
  const auto* y = std::get_if<double>(field("y"));
  if (!pixels || !width || !height || !x || !y ||
      *width <= 0 || *height <= 0 || *width > 4096 || *height > 4096 ||
      pixels->size() != static_cast<size_t>(*width) * *height * 4 ||
      !std::isfinite(*x) || !std::isfinite(*y) ||
      *x < 0 || *x > 1 || *y < 0 || *y > 1) {
    return false;
  }
  *layer = {*pixels, *width, *height, *x, *y};
  return true;
}

  bool HudWindowController::PresentFrame(const flutter::EncodableValue* value, std::string* error) {
    const auto* map = value ? std::get_if<flutter::EncodableMap>(value) : nullptr;
    if (!map) { *error = "Expected a frame map"; return false; }
    auto get = [map](const char* key) -> const flutter::EncodableValue* {
      auto it = map->find(flutter::EncodableValue(key));
      return it == map->end() ? nullptr : &it->second;
    };
    auto wv = get("width"), hv = get("height"), pv = get("pixels"), xv = get("x"), yv = get("y");
    auto w = wv ? std::get_if<int32_t>(wv) : nullptr;
    auto h = hv ? std::get_if<int32_t>(hv) : nullptr;
    auto p = pv ? std::get_if<std::vector<uint8_t>>(pv) : nullptr;
    auto x = xv ? std::get_if<double>(xv) : nullptr;
    auto y = yv ? std::get_if<double>(yv) : nullptr;
    if (!w || !h || !p || !x || !y || *w <= 0 || *h <= 0 || *w > 4096 || *h > 4096 ||
        p->size() != static_cast<size_t>(*w) * *h * 4 || !std::isfinite(*x) ||
        !std::isfinite(*y) || *x < 0 || *x > 1 || *y < 0 || *y > 1) {
      *error = "Invalid premultiplied RGBA frame or normalized position";
      return false;
    }
    auto spv = get("starsPixels");
    const auto* sp = spv ? std::get_if<std::vector<uint8_t>>(spv) : nullptr;
    auto swv = get("starsWidth"), shv = get("starsHeight");
    auto srv = get("starsRightInset"), stv = get("starsTopInset");
    auto sw = swv ? std::get_if<int32_t>(swv) : nullptr;
    auto sh = shv ? std::get_if<int32_t>(shv) : nullptr;
    auto sr = srv ? std::get_if<int32_t>(srv) : nullptr;
    auto st = stv ? std::get_if<int32_t>(stv) : nullptr;
    if ((spv && (!sp || !sw || !sh || !sr || !st || *sw <= 0 || *sh <= 0 ||
                 *sw > 4096 || *sh > 4096 || *sr < 0 || *st < 0 ||
                 *sr > 16384 || *st > 16384 ||
                 sp->size() != static_cast<size_t>(*sw) * *sh * 4)) ||
        (!spv && (swv || shv || srv || stv))) {
      *error = "Invalid wanted stars frame";
      return false;
    }
    OverlayLayer balance, warnings;
    if (!ReadOverlayLayer(get("balance"), &balance) ||
        !ReadOverlayLayer(get("warnings"), &warnings)) {
      *error = "Invalid overlay layer or normalized position";
      return false;
    }
    pixels_ = *p;
    frame_width_ = *w;
    frame_height_ = *h;
    frame_x_ = *x;
    frame_y_ = *y;
    stars_pixels_ = sp ? *sp : std::vector<uint8_t>{};
    stars_width_ = sp ? *sw : 0;
    stars_height_ = sp ? *sh : 0;
    stars_right_inset_ = sp ? *sr : 0;
    stars_top_inset_ = sp ? *st : 0;
    balance_ = std::move(balance);
    warnings_ = std::move(warnings);
    if (overlay_ && bounds_valid_) return DrawFrame(overlay_bounds_, error);
    return true;
  }

  bool HudWindowController::DrawFrame(const RECT& bounds, std::string* error) {
    int width = bounds.right - bounds.left, height = bounds.bottom - bounds.top;
    if (width <= 0 || height <= 0 || width > 16384 || height > 16384) {
      *error = "Invalid monitor dimensions"; return false;
    }
    HDC screen = GetDC(nullptr);
    if (!screen) { *error = WinError("GetDC failed"); return false; }
    HDC dc = CreateCompatibleDC(screen);
    BITMAPINFO bitmap{};
    bitmap.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bitmap.bmiHeader.biWidth = width;
    bitmap.bmiHeader.biHeight = -height;
    bitmap.bmiHeader.biPlanes = 1;
    bitmap.bmiHeader.biBitCount = 32;
    bitmap.bmiHeader.biCompression = BI_RGB;
    void* bits = nullptr;
    HBITMAP image = dc ? CreateDIBSection(screen, &bitmap, DIB_RGB_COLORS, &bits, nullptr, 0) : nullptr;
    if (!image || !bits) {
      *error = WinError("Creating overlay bitmap failed");
      if (image) DeleteObject(image);
      if (dc) DeleteDC(dc);
      ReleaseDC(nullptr, screen);
      return false;
    }
    auto old = SelectObject(dc, image);
    std::memset(bits, 0, static_cast<size_t>(width) * height * 4);
    int ox = static_cast<int>(std::round(std::max(0, width - frame_width_) * frame_x_));
    int oy = static_cast<int>(std::round(std::max(0, height - frame_height_) * frame_y_));
    auto* dst = static_cast<uint8_t*>(bits);
    for (int y = 0; y < std::min(height, frame_height_); ++y) {
      for (int x = 0; x < std::min(width, frame_width_); ++x) {
        size_t src = (static_cast<size_t>(y) * frame_width_ + x) * 4;
        size_t out = (static_cast<size_t>(y + oy) * width + x + ox) * 4;
        dst[out] = pixels_[src + 2]; dst[out + 1] = pixels_[src + 1];
        dst[out + 2] = pixels_[src]; dst[out + 3] = pixels_[src + 3];
      }
    }
    // Composite independently positioned premultiplied RGBA layers over the HUD.
    auto composite = [&](const std::vector<uint8_t>& pixels, int layer_width,
                         int layer_height, int left, int top) {
      for (int y = 0; y < layer_height && y + top < height; ++y) {
        for (int x = 0; x < layer_width && x + left < width; ++x) {
          const size_t src = (static_cast<size_t>(y) * layer_width + x) * 4;
          const size_t out = (static_cast<size_t>(y + top) * width + x + left) * 4;
          const unsigned int inverse = 255 - pixels[src + 3];
          dst[out] = static_cast<uint8_t>(pixels[src + 2] + (dst[out] * inverse + 127) / 255);
          dst[out + 1] = static_cast<uint8_t>(pixels[src + 1] + (dst[out + 1] * inverse + 127) / 255);
          dst[out + 2] = static_cast<uint8_t>(pixels[src] + (dst[out + 2] * inverse + 127) / 255);
          dst[out + 3] = static_cast<uint8_t>(pixels[src + 3] + (dst[out + 3] * inverse + 127) / 255);
        }
      }
    };
    for (const auto* layer : {&balance_, &warnings_}) {
      const int left = static_cast<int>(
          std::round(std::max(0, width - layer->width) * layer->x));
      const int top = static_cast<int>(
          std::round(std::max(0, height - layer->height) * layer->y));
      composite(layer->pixels, layer->width, layer->height, left, top);
    }
    composite(stars_pixels_, stars_width_, stars_height_,
              std::max(0, width - stars_width_ - stars_right_inset_), stars_top_inset_);
    POINT target{bounds.left, bounds.top}, source{0, 0};
    SIZE size{width, height};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    bool ok = UpdateLayeredWindow(overlay_window_, screen, &target, &size, dc, &source, 0, &blend, ULW_ALPHA) != FALSE;
    if (!ok) *error = WinError("UpdateLayeredWindow failed");
    SelectObject(dc, old);
    DeleteObject(image);
    DeleteDC(dc);
    ReleaseDC(nullptr, screen);
    return ok;
  }
bool HudWindowController::Dispose(std::string* error) {
  if (saved_ && !RestoreWindow(error)) return false;
  if (timer_) {
    if (!KillTimer(window_, timer_)) {
      *error = WinError("KillTimer failed");
      return false;
    }
    timer_ = 0;
  }
  if (hook_) {
    if (!UnhookWindowsHookEx(hook_)) {
      *error = WinError("UnhookWindowsHookEx failed");
      return false;
    }
    hook_ = nullptr;
    hook_owner_ = nullptr;
  }
  script_key_down_ = false;
  return true;
}

void HudWindowController::SendEvent(const char* method, const std::string& value) {
  channel_->InvokeMethod(method, std::make_unique<flutter::EncodableValue>(value));
}

std::optional<LRESULT> HudWindowController::HandleMessage(UINT message,
                                                          WPARAM wparam,
                                                          LPARAM lparam) {
  if (message == kToggleMessage) {
    if (hook_) SendEvent("onToggle", "");
    return 0;
  }
  if (message == kCombatToggleMessage) {
    if (hook_) SendEvent("onCombatToggle", "");
    return 0;
  }
  if (message == kScriptTriggerMessage) {
    if (hook_ && wparam == hook_generation_) SendEvent("onScriptTrigger", "");
    return 0;
  }
  if (message == kPanelToggleMessage) {
    if (hook_ && wparam == hook_generation_) SendEvent("onPanelToggle", "");
    return 0;
  }
  if (message == kMiningToggleMessage) {
    if (hook_ && wparam == hook_generation_) SendEvent("onMiningToggle", "");
    return 0;
  }
  if (overlay_ && message == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
  if (overlay_ && message == WM_ACTIVATE) return 0;
  if (overlay_ && message == WM_DPICHANGED) return 0;
  if (message == WM_TIMER && timer_ && wparam == timer_) {
    if (post_error_ != ERROR_SUCCESS) {
      SendEvent("onError", "Posting hotkey event failed (Win32 error " +
                           std::to_string(post_error_) + ")");
      post_error_ = ERROR_SUCCESS;
    }
    if (!overlay_) return 0;
    std::string error;
    if (!RefreshOverlay(&error)) {
      ShowWindow(overlay_window_, SW_HIDE);
      if (last_error_ != error) {
        last_error_ = error;
        SendEvent("onError", error);
      }
    } else {
      last_error_.clear();
    }
    return 0;
  }
  return std::nullopt;
}
