#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

namespace {

// HomeTunes (0.2.30): only one HomeTunes at a time. Each copy reads its files when it starts and saves
// them whole, so with two open the last to save wiped the other's changes. A second start brings the
// open window forward instead. (The mutex isn't closed: Windows lets go of it when HomeTunes ends.)
constexpr const wchar_t kOnlyOne[] = L"Local\\HomeTunes-one-at-a-time";

// Whether this copy may start. Waits a little for one that's just closing (an update restarting it).
bool OnlyCopy() {
  HANDLE mutex = ::CreateMutexW(nullptr, FALSE, kOnlyOne);
  if (mutex == nullptr) return true;
  const ULONGLONG give_up = ::GetTickCount64() + 10000;
  for (;;) {
    const DWORD got = ::WaitForSingleObject(mutex, 200);
    if (got == WAIT_OBJECT_0 || got == WAIT_ABANDONED) return true;
    HWND open = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"HomeTunes");
    if (open != nullptr && ::IsWindowVisible(open)) {
      if (::IsIconic(open)) ::ShowWindow(open, SW_RESTORE);
      ::SetForegroundWindow(open);
      return false;
    }
    if (::GetTickCount64() >= give_up) return false;
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  if (!OnlyCopy()) {
    return EXIT_SUCCESS;
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"HomeTunes", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
