#include "flutter_window.h"

#include <algorithm>
#include <cmath>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include <flutter/standard_method_codec.h>
#include <mmsystem.h>
#include <shobjidl.h>
#include <xinput.h>

#include "flutter/generated_plugin_registrant.h"
#include "mpv/display_mode_manager.h"
#include "mpv/mpv_plugin.h"

namespace {

constexpr UINT_PTR kGamepadTimerId = 0x5659;  // "VY"
constexpr const char* kGamepadNames[14] = {
    "up", "down", "left", "right", "a", "b", "x", "y",
    "lb", "rb", "lt", "rt", "start", "select",
};

using XInputGetStateFn = DWORD(WINAPI*)(DWORD, XINPUT_STATE*);
using JoyGetPosExFn = MMRESULT(WINAPI*)(UINT, LPJOYINFOEX);
using JoyGetDevCapsWFn = MMRESULT(WINAPI*)(UINT_PTR, LPJOYCAPSW, UINT);

// A 32-bit icon from straight (not premultiplied) RGBA pixels.
HICON IconFromRgba(const std::vector<uint8_t>& rgba, int width, int height) {
  if (width <= 0 || height <= 0 || rgba.size() < static_cast<size_t>(width) * height * 4) return nullptr;
  BITMAPV5HEADER bi = {};
  bi.bV5Size = sizeof(bi);
  bi.bV5Width = width;
  bi.bV5Height = -height;  // top-down
  bi.bV5Planes = 1;
  bi.bV5BitCount = 32;
  bi.bV5Compression = BI_BITFIELDS;
  bi.bV5RedMask = 0x00FF0000;
  bi.bV5GreenMask = 0x0000FF00;
  bi.bV5BlueMask = 0x000000FF;
  bi.bV5AlphaMask = 0xFF000000;
  void* bits = nullptr;
  HDC dc = GetDC(nullptr);
  HBITMAP color = CreateDIBSection(dc, reinterpret_cast<BITMAPINFO*>(&bi), DIB_RGB_COLORS, &bits, nullptr, 0);
  ReleaseDC(nullptr, dc);
  if (!color || !bits) return nullptr;
  auto* px = static_cast<uint8_t*>(bits);
  for (size_t i = 0; i < static_cast<size_t>(width) * height; i++) {
    px[i * 4 + 0] = rgba[i * 4 + 2];  // B
    px[i * 4 + 1] = rgba[i * 4 + 1];  // G
    px[i * 4 + 2] = rgba[i * 4 + 0];  // R
    px[i * 4 + 3] = rgba[i * 4 + 3];  // A
  }
  HBITMAP mask = CreateBitmap(width, height, 1, 1, nullptr);
  ICONINFO ii = {};
  ii.fIcon = TRUE;
  ii.hbmMask = mask;
  ii.hbmColor = color;
  HICON icon = CreateIconIndirect(&ii);
  DeleteObject(color);
  DeleteObject(mask);
  return icon;
}

// Every installed font family, sorted, without the vertical-writing "@" twins.
int CALLBACK CollectFontFamily(const LOGFONTW* lf, const TEXTMETRICW*, DWORD, LPARAM param) {
  if (lf->lfFaceName[0] != L'@') reinterpret_cast<std::set<std::wstring>*>(param)->insert(lf->lfFaceName);
  return 1;
}

std::string Utf8(const std::wstring& w) {
  if (w.empty()) return {};
  const int n = WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), nullptr, 0, nullptr, nullptr);
  std::string out(static_cast<size_t>(n), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.c_str(), static_cast<int>(w.size()), out.data(), n, nullptr, nullptr);
  return out;
}

flutter::EncodableList InstalledFontFamilies() {
  std::set<std::wstring> names;
  LOGFONTW lf = {};
  lf.lfCharSet = DEFAULT_CHARSET;
  HDC dc = GetDC(nullptr);
  EnumFontFamiliesExW(dc, &lf, CollectFontFamily, reinterpret_cast<LPARAM>(&names), 0);
  ReleaseDC(nullptr, dc);
  std::vector<std::string> sorted;
  for (const auto& n : names) sorted.push_back(Utf8(n));
  std::sort(sorted.begin(), sorted.end(), [](const std::string& a, const std::string& b) {
    return _stricmp(a.c_str(), b.c_str()) < 0;
  });
  flutter::EncodableList list;
  for (const auto& n : sorted) list.push_back(flutter::EncodableValue(n));
  return list;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());

  // The mpv player (video + music cores), see windows/runner/mpv/.
  MpvPlayerPluginRegisterWithRegistrar(flutter_controller_->engine()->GetRegistrarForPlugin("MpvPlayerPlugin"));
  MpvAudioPlayerPluginRegisterWithRegistrar(
      flutter_controller_->engine()->GetRegistrarForPlugin("MpvAudioPlayerPlugin"));
  MpvAudio2PlayerPluginRegisterWithRegistrar(
      flutter_controller_->engine()->GetRegistrarForPlugin("MpvAudio2PlayerPlugin"));
  MpvAudioListenerPluginRegisterWithRegistrar(
      flutter_controller_->engine()->GetRegistrarForPlugin("MpvAudioListenerPlugin"));

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // helper processes that live and die with VyseTV
  process_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "vyse/process",
      &flutter::StandardMethodCodec::GetInstance());
  process_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() != "adopt") return result->NotImplemented();
        const auto* pid = std::get_if<int32_t>(call.arguments());
        if (!pid) return result->Error("bad-args", "adopt takes a process id");
        if (!kill_job_) {
          kill_job_ = CreateJobObjectW(nullptr, nullptr);
          if (kill_job_) {
            JOBOBJECT_EXTENDED_LIMIT_INFORMATION info = {};
            info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
            SetInformationJobObject(kill_job_, JobObjectExtendedLimitInformation, &info, sizeof(info));
          }
        }
        bool ok = false;
        if (kill_job_) {
          HANDLE proc = OpenProcess(PROCESS_SET_QUOTA | PROCESS_TERMINATE, FALSE, static_cast<DWORD>(*pid));
          if (proc) {
            ok = AssignProcessToJobObject(kill_job_, proc) != FALSE;
            CloseHandle(proc);
          }
        }
        result->Success(flutter::EncodableValue(ok));
      });

  // Settings > Subtitles: the fonts libass can use here
  fonts_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "vyse/fonts",
      &flutter::StandardMethodCodec::GetInstance());
  fonts_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        if (call.method_name() != "families") return result->NotImplemented();
        result->Success(flutter::EncodableValue(InstalledFontFamilies()));
      });

  // Party: flash the taskbar button for a message, and show the unread count on it
  taskbar_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "vyse/taskbar",
      &flutter::StandardMethodCodec::GetInstance());
  taskbar_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        HWND hwnd = GetHandle();
        if (call.method_name() == "flash") {
          // orange until the window comes to the front, like Discord
          if (hwnd && GetForegroundWindow() != hwnd) {
            FLASHWINFO fi = {};
            fi.cbSize = sizeof(fi);
            fi.hwnd = hwnd;
            fi.dwFlags = FLASHW_TRAY | FLASHW_TIMERNOFG;
            FlashWindowEx(&fi);
          }
          result->Success();
        } else if (call.method_name() == "badge") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            SetBadge(nullptr, 0, 0, L"");
            return result->Success();
          }
          auto get = [args](const char* key) -> const flutter::EncodableValue* {
            auto it = args->find(flutter::EncodableValue(key));
            return it == args->end() ? nullptr : &it->second;
          };
          const auto* w = get("w");
          const auto* h = get("h");
          const auto* px = get("rgba");
          const auto* label = get("label");
          std::wstring text;
          if (label) {
            if (const auto* l = std::get_if<std::string>(label)) text.assign(l->begin(), l->end());
          }
          if (w && h && px && std::holds_alternative<int32_t>(*w) && std::holds_alternative<int32_t>(*h) &&
              std::holds_alternative<std::vector<uint8_t>>(*px)) {
            SetBadge(&std::get<std::vector<uint8_t>>(*px), std::get<int32_t>(*w), std::get<int32_t>(*h), text);
          }
          result->Success();
        } else {
          result->NotImplemented();
        }
      });

  gamepad_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "vyse/gamepad",
      &flutter::StandardMethodCodec::GetInstance());
  xinput_dll_ = LoadLibraryW(L"xinput1_4.dll");
  if (!xinput_dll_) xinput_dll_ = LoadLibraryW(L"xinput9_1_0.dll");
  winmm_dll_ = LoadLibraryW(L"winmm.dll");
  if (GetHandle()) SetTimer(GetHandle(), kGamepadTimerId, 16, nullptr);

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::SetBadge(const std::vector<uint8_t>* rgba, int width, int height, const std::wstring& label) {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  ITaskbarList3* taskbar = nullptr;
  if (FAILED(CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&taskbar))) || !taskbar) return;
  if (SUCCEEDED(taskbar->HrInit())) {
    HICON icon = rgba ? IconFromRgba(*rgba, width, height) : nullptr;
    taskbar->SetOverlayIcon(hwnd, icon, icon ? label.c_str() : nullptr);
    if (badge_icon_) DestroyIcon(badge_icon_);
    badge_icon_ = icon;
  }
  taskbar->Release();
}

void FlutterWindow::ResetGamepad() {
  gamepad_mask_ = 0;
  gamepad_stick_x_ = 0.0;
  gamepad_stick_y_ = 0.0;
  if (gamepad_channel_) {
    gamepad_channel_->InvokeMethod("reset", nullptr);
  }
}

void FlutterWindow::PollGamepad() {
  if (!gamepad_channel_) return;
  HWND hwnd = GetHandle();
  if (!hwnd || GetForegroundWindow() != hwnd) return;

  bool any_connected = false;
  std::string active_name;
  uint32_t mask = 0;
  double stick_x = 0.0;
  double stick_y = 0.0;

  if (xinput_dll_) {
    auto get_state = reinterpret_cast<XInputGetStateFn>(GetProcAddress(xinput_dll_, "XInputGetState"));
    if (get_state) {
      for (DWORD i = 0; i < 4; ++i) {
        XINPUT_STATE st = {};
        if (get_state(i, &st) != ERROR_SUCCESS) continue;
        any_connected = true;
        if (active_name.empty()) active_name = "Xbox Controller";
        const WORD b = st.Gamepad.wButtons;
        if (b & XINPUT_GAMEPAD_DPAD_UP) mask |= (1u << 0);
        if (b & XINPUT_GAMEPAD_DPAD_DOWN) mask |= (1u << 1);
        if (b & XINPUT_GAMEPAD_DPAD_LEFT) mask |= (1u << 2);
        if (b & XINPUT_GAMEPAD_DPAD_RIGHT) mask |= (1u << 3);
        if (b & XINPUT_GAMEPAD_A) mask |= (1u << 4);
        if (b & XINPUT_GAMEPAD_B) mask |= (1u << 5);
        if (b & XINPUT_GAMEPAD_X) mask |= (1u << 6);
        if (b & XINPUT_GAMEPAD_Y) mask |= (1u << 7);
        if (b & XINPUT_GAMEPAD_LEFT_SHOULDER) mask |= (1u << 8);
        if (b & XINPUT_GAMEPAD_RIGHT_SHOULDER) mask |= (1u << 9);
        if (st.Gamepad.bLeftTrigger > 128) mask |= (1u << 10);
        if (st.Gamepad.bRightTrigger > 128) mask |= (1u << 11);
        if (b & XINPUT_GAMEPAD_START) mask |= (1u << 12);
        if (b & XINPUT_GAMEPAD_BACK) mask |= (1u << 13);

        const double lx = std::clamp(static_cast<double>(st.Gamepad.sThumbLX) / 32767.0, -1.0, 1.0);
        const double ly = std::clamp(static_cast<double>(st.Gamepad.sThumbLY) / 32767.0, -1.0, 1.0);
        if (std::abs(lx) + std::abs(ly) > std::abs(stick_x) + std::abs(stick_y)) {
          stick_x = lx;
          stick_y = ly;
        }
      }
    }
  }

  // Native PlayStation DualShock 4 / DualSense (Sony VID 0x054C) and generic HID controllers.
  if (winmm_dll_) {
    auto joy_pos = reinterpret_cast<JoyGetPosExFn>(GetProcAddress(winmm_dll_, "joyGetPosEx"));
    auto joy_caps = reinterpret_cast<JoyGetDevCapsWFn>(GetProcAddress(winmm_dll_, "joyGetDevCapsW"));
    if (joy_pos && joy_caps) {
      for (UINT j = 0; j < 4; ++j) {
        JOYCAPSW caps = {};
        if (joy_caps(j, &caps, sizeof(caps)) != JOYERR_NOERROR) continue;
        const bool is_sony = (caps.wMid == 0x054C);
        const bool is_nintendo = (caps.wMid == 0x057E);
        if (any_connected && !is_sony && !is_nintendo) continue;

        JOYINFOEX ji = {};
        ji.dwSize = sizeof(ji);
        ji.dwFlags = JOY_RETURNBUTTONS | JOY_RETURNPOV | JOY_RETURNX | JOY_RETURNY;
        if (joy_pos(j, &ji) != JOYERR_NOERROR) continue;
        any_connected = true;
        if (active_name.empty()) {
          active_name = is_sony ? "PlayStation Controller" : (is_nintendo ? "Switch Controller" : "Game Controller");
        }
        const DWORD btn = ji.dwButtons;
        if (ji.dwPOV != JOY_POVCENTERED && ji.dwPOV < 36000) {
          if (ji.dwPOV >= 31500 || ji.dwPOV <= 4500) mask |= (1u << 0);
          if (ji.dwPOV >= 4500 && ji.dwPOV <= 13500) mask |= (1u << 3);
          if (ji.dwPOV >= 13500 && ji.dwPOV <= 22500) mask |= (1u << 1);
          if (ji.dwPOV >= 22500 && ji.dwPOV <= 31500) mask |= (1u << 2);
        }
        if (is_sony) {
          if (btn & 0x0002u) mask |= (1u << 4);   // Cross -> a
          if (btn & 0x0004u) mask |= (1u << 5);   // Circle -> b
          if (btn & 0x0001u) mask |= (1u << 6);   // Square -> x
          if (btn & 0x0008u) mask |= (1u << 7);   // Triangle -> y
          if (btn & 0x0010u) mask |= (1u << 8);   // L1 -> lb
          if (btn & 0x0020u) mask |= (1u << 9);   // R1 -> rb
          if (btn & 0x0040u) mask |= (1u << 10);  // L2 -> lt
          if (btn & 0x0080u) mask |= (1u << 11);  // R2 -> rt
          if (btn & 0x0200u) mask |= (1u << 12);  // Options -> start
          if (btn & 0x0100u) mask |= (1u << 13);  // Share/Create -> select
        } else {
          if (btn & 0x0001u) mask |= (1u << 4);
          if (btn & 0x0002u) mask |= (1u << 5);
          if (btn & 0x0004u) mask |= (1u << 6);
          if (btn & 0x0008u) mask |= (1u << 7);
          if (btn & 0x0010u) mask |= (1u << 8);
          if (btn & 0x0020u) mask |= (1u << 9);
          if (btn & 0x0080u) mask |= (1u << 12);
          if (btn & 0x0040u) mask |= (1u << 13);
        }
        const double lx = std::clamp((static_cast<double>(ji.dwXpos) - 32767.5) / 32767.5, -1.0, 1.0);
        const double ly = std::clamp(-(static_cast<double>(ji.dwYpos) - 32767.5) / 32767.5, -1.0, 1.0);
        if (std::abs(lx) + std::abs(ly) > std::abs(stick_x) + std::abs(stick_y)) {
          stick_x = lx;
          stick_y = ly;
        }
      }
    }
  }

  if (any_connected != gamepad_connected_) {
    gamepad_connected_ = any_connected;
    const std::string report_name = any_connected ? active_name : gamepad_name_;
    gamepad_name_ = any_connected ? active_name : "";
    flutter::EncodableMap args;
    args[flutter::EncodableValue("connected")] = flutter::EncodableValue(any_connected);
    args[flutter::EncodableValue("name")] = flutter::EncodableValue(report_name);
    gamepad_channel_->InvokeMethod("connection", std::make_unique<flutter::EncodableValue>(args));
  }

  const uint32_t diff = mask ^ gamepad_mask_;
  if (diff != 0) {
    gamepad_mask_ = mask;
    for (int bit = 0; bit < 14; ++bit) {
      if ((diff & (1u << bit)) == 0) continue;
      const bool down = (mask & (1u << bit)) != 0;
      flutter::EncodableMap args;
      args[flutter::EncodableValue("button")] = flutter::EncodableValue(std::string(kGamepadNames[bit]));
      args[flutter::EncodableValue("down")] = flutter::EncodableValue(down);
      gamepad_channel_->InvokeMethod("event", std::make_unique<flutter::EncodableValue>(args));
    }
  }

  if (std::abs(stick_x - gamepad_stick_x_) > 0.03 || std::abs(stick_y - gamepad_stick_y_) > 0.03) {
    gamepad_stick_x_ = stick_x;
    gamepad_stick_y_ = stick_y;
    flutter::EncodableMap args;
    args[flutter::EncodableValue("x")] = flutter::EncodableValue(stick_x);
    args[flutter::EncodableValue("y")] = flutter::EncodableValue(stick_y);
    gamepad_channel_->InvokeMethod("stick", std::make_unique<flutter::EncodableValue>(args));
  }
}

void FlutterWindow::OnDestroy() {
  if (GetHandle()) KillTimer(GetHandle(), kGamepadTimerId);
  gamepad_channel_ = nullptr;
  if (xinput_dll_) {
    FreeLibrary(xinput_dll_);
    xinput_dll_ = nullptr;
  }
  if (winmm_dll_) {
    FreeLibrary(winmm_dll_);
    winmm_dll_ = nullptr;
  }
  taskbar_channel_ = nullptr;
  fonts_channel_ = nullptr;
  if (badge_icon_) {
    DestroyIcon(badge_icon_);
    badge_icon_ = nullptr;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_TIMER:
      if (wparam == kGamepadTimerId) {
        PollGamepad();
        return 0;
      }
      break;
    case WM_ACTIVATE:
      if (LOWORD(wparam) == WA_INACTIVE) {
        ResetGamepad();
      }
      break;
    case WM_DISPLAYCHANGE:
      // One bounded, serialized retry for a display that may have reconnected.
      mpv::DisplayModeManager::RecoverIfNeeded();
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
