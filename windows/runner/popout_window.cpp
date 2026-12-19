// HomeTunes (Part 9, 19 Dec 2026): the pop-out player's window.
//
// The user asked for "a new scaleable poped out version of the video playing that only has the core
// features we need to watch the video, this like how popout windows work on chrome". The pop-out is a
// second window made by desktop_multi_window (its own Flutter engine). This gives that window a
// channel, "hometunes/popout_window", with what desktop_multi_window doesn't do itself:
//   setup {w, h, x?, y?, aspect}  borderless (a thin resizing edge kept), always on top, placed at
//                                 x / y (or the bottom-right corner of the screen), sized w x h
//   aspect <double>               keep this width / height while the edges are dragged
//   startDrag                     move the window with the mouse (the picture is the handle)
//   bounds                        [x, y, w, h] now
//   close                         closes the window (closing it any other way asks Flutter first:
//                                 "closeRequested")
// Let go after moving it near a corner of the screen, and it snaps into that corner.
#include "popout_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <commctrl.h>

#include <map>
#include <memory>
#include <variant>

namespace {

struct Popout {
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel;
  double aspect = 16.0 / 9.0;
  bool may_close = false;  // set by "close": HomeTunes has stopped the player
};

// Main window waiting for the pop-outs to close before it closes (0.2.24), and whether the
// wait is over (all closed, or it took too long).
HWND main_waiting = nullptr;
bool main_may_close = false;
constexpr UINT_PTR kMainCloseTimer = 0x484D;  // "HM"

std::map<HWND, Popout>& Popouts() {
  static std::map<HWND, Popout> popouts;
  return popouts;
}

double NumberOf(const flutter::EncodableMap& m, const char* key, double fallback) {
  auto it = m.find(flutter::EncodableValue(key));
  if (it == m.end()) return fallback;
  if (auto d = std::get_if<double>(&it->second)) return *d;
  if (auto i = std::get_if<int32_t>(&it->second)) return static_cast<double>(*i);
  if (auto l = std::get_if<int64_t>(&it->second)) return static_cast<double>(*l);
  return fallback;
}

RECT WorkAreaOf(HWND hwnd) {
  MONITORINFO mi{sizeof(mi)};
  GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &mi);
  return mi.rcWork;
}

// Keeps the picture's shape while an edge is dragged, and snaps into a corner after a move.
LRESULT CALLBACK PopoutProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam, UINT_PTR id, DWORD_PTR) {
  auto found = Popouts().find(hwnd);
  if (message == WM_SIZING && found != Popouts().end()) {
    auto* r = reinterpret_cast<RECT*>(lparam);
    const double aspect = found->second.aspect;
    const LONG w = r->right - r->left;
    const LONG h = r->bottom - r->top;
    switch (wparam) {
      case WMSZ_LEFT:
      case WMSZ_RIGHT:
        r->bottom = r->top + static_cast<LONG>(w / aspect);
        break;
      case WMSZ_TOP:
      case WMSZ_BOTTOM:
        r->right = r->left + static_cast<LONG>(h * aspect);
        break;
      case WMSZ_TOPLEFT:
      case WMSZ_TOPRIGHT:
        r->top = r->bottom - static_cast<LONG>(w / aspect);
        break;
      default:  // the bottom corners
        r->bottom = r->top + static_cast<LONG>(w / aspect);
        break;
    }
    return TRUE;
  }
  if (message == WM_EXITSIZEMOVE && found != Popouts().end()) {
    RECT r;
    GetWindowRect(hwnd, &r);
    const RECT work = WorkAreaOf(hwnd);
    const LONG w = r.right - r.left, h = r.bottom - r.top, snap = 32;
    LONG x = r.left, y = r.top;
    if (labs(r.left - work.left) < snap) x = work.left;
    if (labs(work.right - r.right) < snap) x = work.right - w;
    if (labs(r.top - work.top) < snap) y = work.top;
    if (labs(work.bottom - r.bottom) < snap) y = work.bottom - h;
    if (x != r.left || y != r.top) {
      SetWindowPos(hwnd, nullptr, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    }
  }
  // Closed some other way (Alt+F4, the taskbar): HomeTunes is asked to close it properly first, so
  // the place is saved and the player stops before the window's engine ends.
  if (message == WM_CLOSE && found != Popouts().end() && !found->second.may_close && found->second.channel) {
    found->second.channel->InvokeMethod("closeRequested", nullptr);
    return 0;
  }
  if (message == WM_GETMINMAXINFO) {
    auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
    info->ptMinTrackSize.x = 240;
    info->ptMinTrackSize.y = 135;
  }
  // WM_DESTROY comes here before desktop_multi_window ends the window's Flutter engine, so the
  // channel lets go of the engine's messenger while it still exists (after that it's freed: letting go
  // later crashed HomeTunes, 19 Dec).
  if (message == WM_DESTROY && found != Popouts().end()) {
    if (found->second.channel) found->second.channel->SetMethodCallHandler(nullptr);
    found->second.channel.release();  // not deleted: its messenger is about to go
    Popouts().erase(found);
    // HomeTunes was closing and waiting for this one: now it can go.
    if (Popouts().empty() && main_waiting != nullptr) {
      KillTimer(main_waiting, kMainCloseTimer);
      main_may_close = true;
      PostMessage(main_waiting, WM_CLOSE, 0, 0);
    }
  }
  if (message == WM_NCDESTROY) RemoveWindowSubclass(hwnd, PopoutProc, id);
  return DefSubclassProc(hwnd, message, wparam, lparam);
}

}  // namespace

bool HandleMainWindowMessage(HWND main, UINT message, WPARAM wparam, LRESULT* result) {
  // Closing HomeTunes with a pop-out open used to end the pop-out's window, and its Flutter
  // engine, while its player still drew into it: HomeTunes crashed on the way out (19 Dec).
  if (message == WM_CLOSE && !main_may_close && !Popouts().empty()) {
    main_waiting = main;
    for (auto& entry : Popouts()) {
      PostMessage(entry.first, WM_CLOSE, 0, 0);  // asks the pop-out's Flutter first ("closeRequested")
    }
    SetTimer(main, kMainCloseTimer, 4000, nullptr);
    *result = 0;
    return true;
  }
  if (message == WM_TIMER && wparam == kMainCloseTimer) {
    // Took too long: close anyway.
    KillTimer(main, kMainCloseTimer);
    main_may_close = true;
    PostMessage(main, WM_CLOSE, 0, 0);
    *result = 0;
    return true;
  }
  return false;
}

void AttachPopoutWindowChannel(flutter::FlutterViewController* controller) {
  HWND view = controller->view()->GetNativeWindow();
  HWND root = GetAncestor(view, GA_ROOT);
  if (root == nullptr) return;
  auto& p = Popouts()[root];
  p.channel = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      controller->engine()->messenger(), "hometunes/popout_window", &flutter::StandardMethodCodec::GetInstance());
  SetWindowSubclass(root, PopoutProc, 7, 0);
  p.channel->SetMethodCallHandler(
      [root](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        auto found = Popouts().find(root);
        if (found == Popouts().end()) {
          result->Error("gone", "The pop-out window has closed");
          return;
        }
        const std::string& name = call.method_name();
        if (name == "setup") {
          const auto* args = call.arguments() ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
          flutter::EncodableMap empty;
          const auto& m = args ? *args : empty;
          found->second.aspect = NumberOf(m, "aspect", 16.0 / 9.0);
          if (found->second.aspect < 0.2 || found->second.aspect > 5) found->second.aspect = 16.0 / 9.0;
          // Borderless: no title bar, but the thick frame stays so every edge can be dragged.
          LONG style = GetWindowLong(root, GWL_STYLE);
          style &= ~(WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX);
          style |= WS_THICKFRAME | WS_POPUP;
          SetWindowLong(root, GWL_STYLE, style);
          LONG ex = GetWindowLong(root, GWL_EXSTYLE);
          SetWindowLong(root, GWL_EXSTYLE, ex | WS_EX_TOOLWINDOW);  // no second taskbar button
          const RECT work = WorkAreaOf(root);
          const int w = static_cast<int>(NumberOf(m, "w", 480));
          const int h = static_cast<int>(NumberOf(m, "h", w / found->second.aspect));
          int x = static_cast<int>(NumberOf(m, "x", work.right - w - 24));
          int y = static_cast<int>(NumberOf(m, "y", work.bottom - h - 24));
          // Somewhere on a screen, or back to the corner.
          RECT want{x, y, x + w, y + h};
          if (MonitorFromRect(&want, MONITOR_DEFAULTTONULL) == nullptr) {
            x = work.right - w - 24;
            y = work.bottom - h - 24;
          }
          SetWindowPos(root, HWND_TOPMOST, x, y, w, h, SWP_FRAMECHANGED | SWP_SHOWWINDOW);
          result->Success();
        } else if (name == "aspect") {
          const auto* a = call.arguments() ? std::get_if<double>(call.arguments()) : nullptr;
          if (a && *a > 0.2 && *a < 5) {
            found->second.aspect = *a;
            RECT r;
            GetWindowRect(root, &r);
            SetWindowPos(root, nullptr, 0, 0, r.right - r.left, static_cast<int>((r.right - r.left) / *a),
                         SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
          }
          result->Success();
        } else if (name == "startDrag") {
          ReleaseCapture();
          SendMessage(root, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          result->Success();
        } else if (name == "bounds") {
          RECT r;
          GetWindowRect(root, &r);
          result->Success(flutter::EncodableValue(flutter::EncodableList{
              flutter::EncodableValue(static_cast<int>(r.left)), flutter::EncodableValue(static_cast<int>(r.top)),
              flutter::EncodableValue(static_cast<int>(r.right - r.left)),
              flutter::EncodableValue(static_cast<int>(r.bottom - r.top))}));
        } else if (name == "close") {
          found->second.may_close = true;
          result->Success();
          PostMessage(root, WM_CLOSE, 0, 0);
        } else if (name == "focus") {
          SetForegroundWindow(root);
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}
