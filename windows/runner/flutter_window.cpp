#include "flutter_window.h"

#include <optional>

#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kTrayOpen = 1;
constexpr UINT kTrayQuit = 2;

std::wstring TextArgument(const flutter::EncodableMap& map, const char* key) {
  const auto found = map.find(flutter::EncodableValue(key));
  if (found == map.end() ||
      !std::holds_alternative<std::string>(found->second)) {
    return L"";
  }
  const auto& utf8 = std::get<std::string>(found->second);
  const int size = static_cast<int>(utf8.size());
  const int length =
      ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), size, nullptr, 0);
  std::wstring wide(length, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), size, wide.data(), length);
  return wide;
}

}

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
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "com.dailytracker/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (call.method_name() == "show") {
      ShowWindowAgain();
      result->Success();
      return;
    }
    if (call.method_name() == "setTray" && args) {
      SetTray(*args);
      result->Success(flutter::EncodableValue(tray_ready_));
      return;
    }
    if (call.method_name() != "setFrame" || !args) {
      result->NotImplemented();
      return;
    }
    const auto dark = args->find(flutter::EncodableValue("dark"));
    const auto caption = args->find(flutter::EncodableValue("caption"));
    const auto text = args->find(flutter::EncodableValue("text"));
    if (dark == args->end() || caption == args->end() || text == args->end() ||
        !std::holds_alternative<bool>(dark->second) ||
        !std::holds_alternative<int32_t>(caption->second) ||
        !std::holds_alternative<int32_t>(text->second)) {
      result->Error("bad_args");
      return;
    }
    const auto color = [](const flutter::EncodableValue& value) {
      const int32_t rgb = std::get<int32_t>(value);
      return RGB((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);
    };
    SetFrame(std::get<bool>(dark->second), color(caption->second),
             color(text->second));
    result->Success();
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

void FlutterWindow::SetTray(const flutter::EncodableMap& texts) {
  tray_open_ = TextArgument(texts, "open");
  tray_quit_ = TextArgument(texts, "quit");
  tray_hint_ = TextArgument(texts, "hint");
  if (tray_ready_ || !GetHandle()) {
    return;
  }
  taskbar_created_ = ::RegisterWindowMessageW(L"TaskbarCreated");
  show_again_ = ::RegisterWindowMessageW(L"Fiveam.ShowWindow");
  tray_.cbSize = sizeof(tray_);
  tray_.hWnd = GetHandle();
  tray_.uID = 1;
  tray_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  tray_.uCallbackMessage = kTrayMessage;
  if (!tray_.hIcon) {
    tray_.hIcon = static_cast<HICON>(::LoadImageW(
        ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
        ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON),
        LR_DEFAULTCOLOR));
  }
  ::wcscpy_s(tray_.szTip, L"Fiveam");
  tray_ready_ = AddTrayIcon();
}

bool FlutterWindow::AddTrayIcon() {
  return ::Shell_NotifyIconW(NIM_ADD, &tray_) != FALSE;
}

void FlutterWindow::HideToTray() {
  in_tray_ = true;
  ::ShowWindow(GetHandle(), SW_HIDE);
  if (tray_hint_.empty()) {
    return;
  }
  NOTIFYICONDATAW note = tray_;
  note.uFlags = NIF_INFO;
  note.dwInfoFlags = NIIF_NONE;
  ::wcscpy_s(note.szInfoTitle, L"Fiveam");
  ::wcsncpy_s(note.szInfo, tray_hint_.c_str(), _TRUNCATE);
  tray_hint_.clear();
  if (::Shell_NotifyIconW(NIM_MODIFY, &note) && channel_) {
    channel_->InvokeMethod("trayHintShown", nullptr);
  }
}

void FlutterWindow::ShowWindowAgain() {
  in_tray_ = false;
  const HWND window = GetHandle();
  ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window);
}

void FlutterWindow::OpenTrayMenu() {
  const HWND window = GetHandle();
  const HMENU menu = ::CreatePopupMenu();
  if (!menu) {
    return;
  }
  ::AppendMenuW(menu, MF_STRING, kTrayOpen, tray_open_.c_str());
  ::AppendMenuW(menu, MF_STRING, kTrayQuit, tray_quit_.c_str());
  ::SetMenuDefaultItem(menu, kTrayOpen, FALSE);
  POINT at;
  ::GetCursorPos(&at);
  ::SetForegroundWindow(window);
  const int chosen =
      ::TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                       at.x, at.y, 0, window, nullptr);
  ::DestroyMenu(menu);
  ::PostMessageW(window, WM_NULL, 0, 0);
  if (chosen == kTrayOpen) {
    ShowWindowAgain();
  } else if (chosen == kTrayQuit) {
    ::PostMessageW(window, WM_CLOSE, 0, 0);
  }
}

void FlutterWindow::OnDestroy() {
  if (tray_ready_) {
    ::Shell_NotifyIconW(NIM_DELETE, &tray_);
    tray_ready_ = false;
  }
  channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (tray_ready_) {
    if (message == WM_SYSCOMMAND && (wparam & 0xFFF0) == SC_CLOSE) {
      HideToTray();
      return 0;
    }
    if (message == kTrayMessage) {
      if (lparam == WM_LBUTTONUP) {
        ShowWindowAgain();
      } else if (lparam == WM_RBUTTONUP) {
        OpenTrayMenu();
      }
      return 0;
    }
    if (message == taskbar_created_) {
      AddTrayIcon();
    } else if (message == show_again_) {
      if (in_tray_) {
        ShowWindowAgain();
      }
      return 0;
    }
  }
  if (message == WM_SETICON && wparam == ICON_SMALL && lparam) {
    tray_.hIcon = reinterpret_cast<HICON>(lparam);
    if (tray_ready_) {
      ::Shell_NotifyIconW(NIM_MODIFY, &tray_);
    }
  }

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
      // The message can come before the Flutter view exists or after it is
      // gone.
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
