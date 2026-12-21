#ifndef CRASH_SCREEN_MARK_H
#define CRASH_SCREEN_MARK_H

#include <stddef.h>

/// Called once the whole text is on the stack. The text stays there until this returns.
typedef void (*crash_screen_park)(void *_Nullable context);

/// Calls one function per character of `text`, then `park`. The last character is called first, so
/// the innermost frame is the first character and a crash log reads downwards: `screen_C`,
/// `screen_h`, `screen_a`, `screen_t`. `/` is `screen___then`, between two screens, and anything
/// other than an ASCII letter, a digit or `_` is `screen___other`.
void crash_screens_newest_first(const char *_Nonnull text, size_t length,
                                crash_screen_park _Nonnull park, void *_Nullable context);

#endif
