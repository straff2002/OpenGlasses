/* Transcribes one recording with TinyASR (Plan PX). This app's own interface, not upstream's: one
 * recording at a time, one language, no live mode.
 *
 * Audio is mono float at 16 kHz. Calls on one transcription must not overlap. An internal error ends
 * the transcription and not the app: the call says so and every later call on it does too. */
#ifndef AVENKIN_TINYASR_H
#define AVENKIN_TINYASR_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct avk_asr avk_asr;

enum { AVK_ASR_OK = 0, AVK_ASR_FAILED = -1 };

/* Opens the two model files for one language. NULL when they can't be used, with the reason in
 * `reason`, which may be NULL. */
avk_asr *avk_asr_open(const char *model_path, const char *vad_path, const char *language, char *reason,
                      size_t reason_length);

/* Adds audio. */
int32_t avk_asr_push(avk_asr *asr, const float *samples, size_t count);

/* Says there is no more audio. */
int32_t avk_asr_finish(avk_asr *asr);

/* The next words that are ready. One word per line: start, end, 1 when it joins the word before
 * without a space and 0 otherwise, then the text, with a tab between each. NULL when there are none:
 * more audio is needed, the recording is done, or it failed (avk_asr_failed). Valid until the next
 * call on `asr`. */
const char *avk_asr_next(avk_asr *asr);

/* 1 once an internal error has ended the transcription. */
int32_t avk_asr_failed(const avk_asr *asr);

void avk_asr_close(avk_asr *asr);

#ifdef __cplusplus
}
#endif

#endif
