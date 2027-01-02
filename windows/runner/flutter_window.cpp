#include "flutter_window.h"

#include <algorithm>
#include <cmath>
#include <endpointvolume.h>
#include <mmdeviceapi.h>
#include <optional>
#include <wrl/client.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::optional<double> SystemMediaVolume(std::optional<double> target) {
  HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  const bool uninit = SUCCEEDED(hr);
  struct ComGuard {
    bool should_uninit;
    ~ComGuard() {
      if (should_uninit) CoUninitialize();
    }
  } guard{uninit};
  if (FAILED(hr) && hr != RPC_E_CHANGED_MODE) return std::nullopt;

  Microsoft::WRL::ComPtr<IMMDeviceEnumerator> enumerator;
  hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                        CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&enumerator));
  if (FAILED(hr) || !enumerator) return std::nullopt;

  Microsoft::WRL::ComPtr<IMMDevice> device;
  hr = enumerator->GetDefaultAudioEndpoint(eRender, eMultimedia, &device);
  if (FAILED(hr) || !device) {
    hr = enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &device);
    if (FAILED(hr) || !device) return std::nullopt;
  }

  Microsoft::WRL::ComPtr<IAudioEndpointVolume> endpoint;
  hr = device->Activate(__uuidof(IAudioEndpointVolume), CLSCTX_INPROC_SERVER,
                        nullptr, &endpoint);
  if (FAILED(hr) || !endpoint) return std::nullopt;

  if (target.has_value()) {
    if (!std::isfinite(*target)) return std::nullopt;
    const float clamped = static_cast<float>(std::clamp(*target, 0.0, 1.0));
    if (FAILED(endpoint->SetMasterVolumeLevelScalar(clamped, nullptr))) {
      return std::nullopt;
    }
    if (clamped > 0.0f) {
      BOOL muted = FALSE;
      if (SUCCEEDED(endpoint->GetMute(&muted)) && muted) {
        endpoint->SetMute(FALSE, nullptr);
      }
    }
  }

  float current = 0.0f;
  if (FAILED(endpoint->GetMasterVolumeLevelScalar(&current))) {
    return std::nullopt;
  }
  BOOL muted = FALSE;
  if (!target.has_value() && SUCCEEDED(endpoint->GetMute(&muted)) && muted) {
    return 0.0;
  }
  return std::clamp(static_cast<double>(current), 0.0, 1.0);
}

bool HasTouchScreen() {
  const int digitizer = GetSystemMetrics(SM_DIGITIZER);
  return ((digitizer & (NID_INTEGRATED_TOUCH | NID_EXTERNAL_TOUCH)) != 0) ||
         GetSystemMetrics(SM_MAXIMUMTOUCHES) > 0;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

// Keep the same Flutter view and textures. In particular, restoring a formerly
// maximized window must also restore its original non-maximized bounds.
bool FlutterWindow::SetPlayerMiniWindow(bool enabled) {
  if (mini_active_ == enabled) return true;
  HWND hwnd = GetHandle();
  if (!hwnd) return false;
  if (enabled) {
    if (saved_style_ != 0) return false;
    const auto screen = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    mini_placement_.length = sizeof(mini_placement_);
    if (!GetWindowPlacement(hwnd, &mini_placement_) ||
        !GetMonitorInfo(screen, &monitor)) return false;
    was_topmost_ = (GetWindowLongPtr(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0;
    const RECT& work = monitor.rcWork;
    const int dpi = static_cast<int>(FlutterDesktopGetDpiForMonitor(screen));
    const int margin = MulDiv(20, dpi, 96);
    const int width = std::min<int>(MulDiv(416, dpi, 96),
                                    work.right - work.left - 2 * margin);
    const int height = std::min<int>(MulDiv(272, dpi, 96),
                                     work.bottom - work.top - 2 * margin);
    if (width <= 0 || height <= 0) return false;
    if (IsZoomed(hwnd)) ShowWindow(hwnd, SW_RESTORE);
    if (!SetWindowPos(hwnd, HWND_TOPMOST, work.right - width - margin,
                      work.bottom - height - margin, width, height,
                      SWP_NOACTIVATE)) {
      SetWindowPlacement(hwnd, &mini_placement_);
      return false;
    }
    mini_active_ = true;
  } else {
    const auto level = was_topmost_ ? HWND_TOPMOST : HWND_NOTOPMOST;
    if (!SetWindowPos(hwnd, level, 0, 0, 0, 0,
                      SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE) ||
        !SetWindowPlacement(hwnd, &mini_placement_)) return false;
    mini_active_ = false;
  }
  return true;
}

void FlutterWindow::SetPlayerFullscreen(bool enabled) {
  if (mini_active_) return;
  if (enabled == (saved_style_ != 0)) return;
  HWND hwnd = GetHandle();
  if (enabled) {
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    placement_.length = sizeof(placement_);
    if (!GetWindowPlacement(hwnd, &placement_) ||
        !GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                        &monitor)) return;
    saved_style_ = GetWindowLongPtr(hwnd, GWL_STYLE);
    SetWindowLongPtr(hwnd, GWL_STYLE, saved_style_ & ~WS_OVERLAPPEDWINDOW);
    const RECT& r = monitor.rcMonitor;
    SetWindowPos(hwnd, HWND_TOP, r.left, r.top, r.right - r.left,
                 r.bottom - r.top, SWP_FRAMECHANGED | SWP_NOACTIVATE);
  } else {
    SetWindowLongPtr(hwnd, GWL_STYLE, saved_style_);
    saved_style_ = 0;
    SetWindowPlacement(hwnd, &placement_);
    SetWindowPos(hwnd, nullptr, 0, 0, 0, 0, SWP_FRAMECHANGED | SWP_NOMOVE |
                 SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
  }
}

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
  flutter::MethodChannel<> pip_channel(
      flutter_controller_->engine()->messenger(), "techpie/player_pip",
      &flutter::StandardMethodCodec::GetInstance());
  pip_channel.SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& name = call.method_name();
    if (name == "supported") {
      result->Success(flutter::EncodableValue(true));
    } else if (name == "enter" || name == "exit" || name == "dispose") {
      result->Success(flutter::EncodableValue(SetPlayerMiniWindow(name == "enter")));
    } else {
      result->NotImplemented();
    }
  });
  flutter::MethodChannel<> player_channel(
      flutter_controller_->engine()->messenger(), "techpie/player_fullscreen",
      &flutter::StandardMethodCodec::GetInstance());
  player_channel.SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& name = call.method_name();
    if (name == "enter" || name == "exit") {
      SetPlayerFullscreen(name == "enter");
      result->Success();
    } else if (name == "hasTouchScreen") {
      result->Success(flutter::EncodableValue(HasTouchScreen()));
    } else if (name == "mediaVolume") {
      const auto volume = SystemMediaVolume(std::nullopt);
      if (volume.has_value()) {
        result->Success(flutter::EncodableValue(*volume));
      } else {
        result->Error("media_volume", "Media volume unavailable");
      }
    } else if (name == "setMediaVolume") {
      const double* arg =
          call.arguments() ? std::get_if<double>(call.arguments()) : nullptr;
      const auto volume =
          arg ? SystemMediaVolume(*arg) : std::optional<double>{};
      if (volume.has_value()) {
        result->Success(flutter::EncodableValue(*volume));
      } else {
        result->Error("media_volume", "Media volume unavailable");
      }
    } else {
      result->NotImplemented();
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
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
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
