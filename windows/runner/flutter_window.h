#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <shellapi.h>

#include <memory>
#include <string>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // The app sets the color of the title bar.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  void SetTray(const flutter::EncodableMap& texts);
  bool AddTrayIcon();
  void HideToTray();
  void ShowWindowAgain();
  void OpenTrayMenu();

  NOTIFYICONDATAW tray_ = {};
  bool tray_ready_ = false;
  bool in_tray_ = false;
  std::wstring tray_open_;
  std::wstring tray_quit_;
  std::wstring tray_hint_;
  UINT taskbar_created_ = 0;
  UINT show_again_ = 0;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
