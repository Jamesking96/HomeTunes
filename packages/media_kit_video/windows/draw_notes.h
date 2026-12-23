// HomeTunes: what the video drawing noticed, for the app's Playback log, and spotting a picture
// that flashes black between two ordinary ones. See HOMETUNES_CHANGES.md.

#ifndef HOMETUNES_DRAW_NOTES_H_
#define HOMETUNES_DRAW_NOTES_H_

#include <cstdint>
#include <functional>

struct DrawNote {
  // Draws that had to wait for the last copy since the last note, and the longest wait.
  int32_t waits = 0;
  int32_t longest_wait_ms = 0;
  // Pictures shown black between two bright ones, and for how long (0: none).
  int32_t black_pictures = 0;
  int32_t black_ms = 0;
};

using DrawNoteCallback = std::function<void(const DrawNote&)>;

// Told about every picture handed to Flutter. A fade or a dark scene isn't a flash: the pictures
// just before and just after the black must both be bright, and the black at most a second long.
class BlackPictureWatch {
 public:
  static constexpr int kBlack = 2;     // every sampled value at most this: black
  static constexpr int kBright = 16;   // the average at least this: an ordinary picture
  static constexpr int64_t kLongestMs = 1000;

  // [average] and [brightest] of the picture's sampled values (0-255). True when a flash has just
  // ended; [note] then says how many pictures and how long.
  bool Shown(int average, int brightest, int64_t now_ms, DrawNote* note) {
    if (brightest <= kBlack) {
      if (pictures_ == 0) {
        if (!bright_before_) return false;
        since_ms_ = now_ms;
      }
      pictures_++;
      return false;
    }
    const bool bright = average >= kBright;
    const int64_t lasted = now_ms - since_ms_;
    const bool flash = pictures_ > 0 && bright && lasted <= kLongestMs;
    if (flash) {
      note->black_pictures = pictures_;
      note->black_ms = static_cast<int32_t>(lasted);
    }
    pictures_ = 0;
    bright_before_ = bright;
    return flash;
  }

 private:
  bool bright_before_ = false;
  int32_t pictures_ = 0;
  int64_t since_ms_ = 0;
};

#endif  // HOMETUNES_DRAW_NOTES_H_
