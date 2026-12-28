#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // One Fiveam at a time: a second copy would write the same app data and
  // use the same sign-in port. It shows the running window instead.
  HANDLE single_instance =
      ::CreateMutexW(nullptr, TRUE, L"Local\\Fiveam.SingleInstance");
  if (single_instance != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND running = ::FindWindowW(L"FIVEAM_WIN32_WINDOW", nullptr);
    // Not visible yet: the first copy still starts and shows itself.
    if (running != nullptr && ::IsWindowVisible(running)) {
      if (::IsIconic(running)) {
        ::ShowWindow(running, SW_RESTORE);
      }
      ::SetForegroundWindow(running);
    } else if (running != nullptr) {
      DWORD process = 0;
      ::GetWindowThreadProcessId(running, &process);
      ::AllowSetForegroundWindow(process);
      ::PostMessageW(running, ::RegisterWindowMessageW(L"Fiveam.ShowWindow"),
                     0, 0);
    }
    ::CloseHandle(single_instance);
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  // Skia renderer: on Windows it uses about half the memory of Impeller
  // (measured 283 MB vs 540-610 MB on the same screens).
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"Fiveam", origin, size)) {
    ::MessageBoxW(nullptr,
                  L"Fiveam \x043D\x0435 \x0437\x0430\x043F\x0443\x0441\x0442\x0438\x0432\x0441\x044F. "
                  L"\x041F\x0435\x0440\x0435\x0432\x0441\x0442\x0430\x043D\x043E\x0432\x0456\x0442\x044C \x0437\x0430\x0441\x0442\x043E\x0441\x0443\x043D\x043E\x043A.\n\n"
                  L"Fiveam could not start. Please install the app again.",
                  L"Fiveam", MB_OK | MB_ICONERROR);
    ::CoUninitialize();
    if (single_instance != nullptr) {
      ::ReleaseMutex(single_instance);
      ::CloseHandle(single_instance);
    }
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  if (single_instance != nullptr) {
    ::ReleaseMutex(single_instance);
    ::CloseHandle(single_instance);
  }
  return EXIT_SUCCESS;
}
