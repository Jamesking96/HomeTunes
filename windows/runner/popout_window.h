// HomeTunes (Part 9, 19 Dec 2026): the pop-out player's window (lib/ui/popout/).
#ifndef RUNNER_POPOUT_WINDOW_H_
#define RUNNER_POPOUT_WINDOW_H_

#include <flutter/flutter_view_controller.h>

// Gives a window made by desktop_multi_window the "hometunes/popout_window" channel, so the
// pop-out can make itself a borderless, always-on-top, resizable video window.
void AttachPopoutWindowChannel(flutter::FlutterViewController* controller);

#endif  // RUNNER_POPOUT_WINDOW_H_
