// Upstream's mtmd-model.cpp, unchanged, compiled so that it only ever finds a picture encoder.
//
// A vision file can carry an audio encoder beside the picture encoder (Gemma 4's do), and upstream
// loads whatever the file says it has. This app sends no audio to a model, so the audio tower would
// be memory taken for nothing. Renaming the keys the loader looks up means it is not found, and its
// tensors are left on disk.
#include "mtmd-impl.h"

#undef KEY_HAS_AUDIO_ENC
#define KEY_HAS_AUDIO_ENC "og.left_out.has_audio_encoder"
#undef KEY_HAS_GEN_AUDIO_ENC
#define KEY_HAS_GEN_AUDIO_ENC "og.left_out.has_gen_audio_encoder"

#include "mtmd-model.cpp"
