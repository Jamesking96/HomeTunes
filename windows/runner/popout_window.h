// HomeTunes (Part 9, 19 Dec 2026): the pop-out player's window (lib/ui/popout/).
#ifndef RUNNER_POPOUT_WINDOW_H_
#define RUNNER_POPOUT_WINDOW_H_

#include <flutter/flutter_view_controller.h>

// Gives a window made by desktop_multi_window the "hometunes/popout_window" channel, so the
// pop-out can make itself a borderless, always-on-top, resizable video window.
void AttachPopoutWindowChannel(flutter::FlutterViewController* controller);

// For HomeTunes' main window: closing it while a pop-out is open first closes the pop-out
// properly (place saved, its player stopped) and closes the main window once that's done, or
// after a few seconds at most. True when [message] was handled here (return [*result]).
bool HandleMainWindowMessage(HWND main, UINT message, WPARAM wparam, LRESULT* result);

#endif  // RUNNER_POPOUT_WINDOW_H_
