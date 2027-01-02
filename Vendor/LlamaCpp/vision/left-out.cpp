// Stands in for the parts of llama.cpp's picture library that vision/CMakeLists.txt does not compile.
//
// mtmd.cpp, mtmd-graph.cpp and mtmd-subcontext.cpp name every encoder and audio front end upstream
// supports, so the linker needs an answer for each. None of these should ever run: audio is never
// found in a file (mtmd-model-pictures.cpp), and LlamaCppVision.mm refuses a projector type that is
// not compiled before it opens the file. If one is reached anyway it throws, which the wrapper
// turns into a failed photo turn.
//
// The list follows the pinned revision. A family or front end added upstream shows up as an
// undefined symbol when Scripts/build-llamacpp-framework.sh links its check program.
#include "models/models.h"
#include "mtmd-audio.h"
#include "mtmd-subcontext.h"

#include <stdexcept>

[[noreturn]] static void left_out(const char * what) {
    throw std::runtime_error(std::string("not compiled into this app: ") + what);
}

//
// encoders
//

#define OG_LEFT_OUT_ENCODER(type) \
    ggml_cgraph * type::build() { left_out(#type); }

OG_LEFT_OUT_ENCODER(mtmd_graph_siglip)
OG_LEFT_OUT_ENCODER(mtmd_graph_nemotron_transcribe)
OG_LEFT_OUT_ENCODER(mtmd_graph_pixtral)
OG_LEFT_OUT_ENCODER(mtmd_graph_deepseek4v)
OG_LEFT_OUT_ENCODER(mtmd_graph_magevl)
OG_LEFT_OUT_ENCODER(mtmd_graph_sensenova_u1)
OG_LEFT_OUT_ENCODER(mtmd_graph_lfm3vl)
OG_LEFT_OUT_ENCODER(mtmd_graph_ling3vl)
OG_LEFT_OUT_ENCODER(mtmd_graph_minimax_m3)
OG_LEFT_OUT_ENCODER(mtmd_graph_mimovl)
OG_LEFT_OUT_ENCODER(mtmd_graph_step3vl)
OG_LEFT_OUT_ENCODER(mtmd_graph_youtuvl)
OG_LEFT_OUT_ENCODER(mtmd_graph_yasa2)
OG_LEFT_OUT_ENCODER(mtmd_graph_minicpmv)
OG_LEFT_OUT_ENCODER(mtmd_graph_minicpmv4_6)
OG_LEFT_OUT_ENCODER(mtmd_graph_internvl)
OG_LEFT_OUT_ENCODER(mtmd_graph_nemotron_v2_vl)
OG_LEFT_OUT_ENCODER(mtmd_graph_nemotron_omni)
OG_LEFT_OUT_ENCODER(mtmd_graph_llama4)
OG_LEFT_OUT_ENCODER(mtmd_graph_kimivl)
OG_LEFT_OUT_ENCODER(mtmd_graph_paddleocr)
OG_LEFT_OUT_ENCODER(mtmd_graph_dotsocr)
OG_LEFT_OUT_ENCODER(mtmd_graph_dots3note_a)
OG_LEFT_OUT_ENCODER(mtmd_graph_cogvlm)
OG_LEFT_OUT_ENCODER(mtmd_graph_llava)
OG_LEFT_OUT_ENCODER(mtmd_graph_whisper_enc)
OG_LEFT_OUT_ENCODER(mtmd_graph_voxtral_rt)
OG_LEFT_OUT_ENCODER(mtmd_graph_deepseekocr)
OG_LEFT_OUT_ENCODER(mtmd_graph_deepseekocr2)
OG_LEFT_OUT_ENCODER(mtmd_graph_conformer)
OG_LEFT_OUT_ENCODER(mtmd_graph_chatterbox_spkenc)
OG_LEFT_OUT_ENCODER(mtmd_graph_chatterbox)
OG_LEFT_OUT_ENCODER(mtmd_graph_lfm3a)
OG_LEFT_OUT_ENCODER(mtmd_graph_granite_speech)
OG_LEFT_OUT_ENCODER(mtmd_graph_muse_spark_audio)
OG_LEFT_OUT_ENCODER(mtmd_graph_gemma4a)
OG_LEFT_OUT_ENCODER(mtmd_graph_gemma4ua)
OG_LEFT_OUT_ENCODER(mtmd_graph_glm4v)
OG_LEFT_OUT_ENCODER(mtmd_graph_hunyuanvl)
OG_LEFT_OUT_ENCODER(mtmd_graph_mobilenetv5)
OG_LEFT_OUT_ENCODER(mtmd_graph_qwen3a)
OG_LEFT_OUT_ENCODER(mtmd_graph_mimo_audio)
OG_LEFT_OUT_ENCODER(mtmd_graph_qwen3tts_spkenc)
OG_LEFT_OUT_ENCODER(mtmd_graph_qwen3tts_gen)
OG_LEFT_OUT_ENCODER(mtmd_graph_pockettts_spkenc)
OG_LEFT_OUT_ENCODER(mtmd_graph_pockettts_gen)
OG_LEFT_OUT_ENCODER(mtmd_graph_drama3_gen)
OG_LEFT_OUT_ENCODER(mtmd_graph_soprano)
OG_LEFT_OUT_ENCODER(mtmd_graph_lfm3a_gen)
OG_LEFT_OUT_ENCODER(mtmd_graph_kimik25)
OG_LEFT_OUT_ENCODER(mtmd_graph_parakeet)
OG_LEFT_OUT_ENCODER(mtmd_graph_exaone4_5)
OG_LEFT_OUT_ENCODER(mtmd_graph_granite4_vision)
OG_LEFT_OUT_ENCODER(mtmd_graph_muse_glimmer)
OG_LEFT_OUT_ENCODER(mtmd_graph_granite_docling_v2)
OG_LEFT_OUT_ENCODER(mtmd_graph_hy_v4)
OG_LEFT_OUT_ENCODER(mtmd_graph_inkling2v)
OG_LEFT_OUT_ENCODER(mtmd_graph_vibevoice_asr)
OG_LEFT_OUT_ENCODER(mtmd_graph_fish_rt_a)
OG_LEFT_OUT_ENCODER(mtmd_graph_fish_s2_spkenc)
OG_LEFT_OUT_ENCODER(mtmd_graph_fish_s2_gen)
OG_LEFT_OUT_ENCODER(mtmd_graph_zonos3_spkenc)
OG_LEFT_OUT_ENCODER(mtmd_graph_zonos3_gen)
OG_LEFT_OUT_ENCODER(mtmd_graph_yue2_gen)
OG_LEFT_OUT_ENCODER(mtmd_graph_voxcpm2_spkenc)
OG_LEFT_OUT_ENCODER(mtmd_graph_voxcpm2_gen)
OG_LEFT_OUT_ENCODER(mtmd_graph_reverb_spkenc)
OG_LEFT_OUT_ENCODER(mtmd_graph_reverb_gen)
OG_LEFT_OUT_ENCODER(mtmd_graph_music3_gen)
OG_LEFT_OUT_ENCODER(mtmd_graph_moshi)
OG_LEFT_OUT_ENCODER(mtmd_graph_moshi_gen)
OG_LEFT_OUT_ENCODER(mtmd_graph_kokoro)
OG_LEFT_OUT_ENCODER(mtmd_graph_tiny_voca)
OG_LEFT_OUT_ENCODER(mtmd_graph_cohere_asr_v2)

ggml_tensor * mtmd_graph_mimovl::build_mm(ggml_tensor *, ggml_tensor *) const { left_out("mimovl"); }
ggml_tensor * mtmd_graph_gemma4a::build_mm(ggml_tensor *, ggml_tensor *) const { left_out("gemma4a"); }
ggml_tensor * mtmd_graph_pixtral::build_mm(ggml_tensor *, ggml_tensor *) const { left_out("pixtral"); }
ggml_tensor * mtmd_graph_muse_glimmer::build_mm(ggml_tensor *, ggml_tensor *) const { left_out("muse_glimmer"); }
ggml_tensor * mtmd_graph_reverb_spkenc::build_mm(ggml_tensor *, ggml_tensor *) const { left_out("reverb_spkenc"); }

bool mtmd_graph_nemotron_transcribe::encode_windows(mtmd_subcontext *, const mtmd_model &, mtmd_subctx_encode_params *) {
    left_out("nemotron_transcribe");
}
void mtmd_graph_soprano::decode_spectrum(const mtmd_model &, const std::vector<float> &, std::vector<float> &) {
    left_out("soprano");
}
int mtmd_graph_kokoro::prosody(const mtmd_model &, const float *, int, const float *, int, const float *, float,
                               std::vector<float> &, std::vector<float> &) {
    left_out("kokoro");
}
int mtmd_graph_kokoro::har_source(const mtmd_model &, const std::vector<float> &, std::mt19937 &, std::vector<float> &) {
    left_out("kokoro");
}
int mtmd_graph_kokoro::n_har_of(int) { left_out("kokoro"); }
void mtmd_graph_kokoro::istft(const std::vector<float> &, std::vector<float> &) { left_out("kokoro"); }
void mtmd_graph_tiny_voca::synth(const std::vector<float> &, const std::vector<float> &, std::mt19937 &, std::vector<float> &) {
    left_out("tiny_voca");
}
std::string mtmd_graph_tiny_voca::g2p(const mtmd_tiny_voca &, const std::string &) { left_out("tiny_voca"); }
int64_t mtmd_graph_music3_gen::latent_frames(int64_t) { left_out("music3"); }
std::vector<float> mtmd_graph_voxcpm2_gen::time_embd(int, int) { left_out("voxcpm2"); }

#define OG_LEFT_OUT_STATE(name) \
    std::vector<c2w_state_slot> name(const mtmd_hparams &, const mtmd_model &) { left_out(#name); }

OG_LEFT_OUT_STATE(list_c2w_state_slots)
OG_LEFT_OUT_STATE(list_drama3_state_slots)
OG_LEFT_OUT_STATE(list_pockettts_state_slots)
OG_LEFT_OUT_STATE(list_lfm3a_gen_state_slots)
OG_LEFT_OUT_STATE(list_lfm3a_state_slots)
OG_LEFT_OUT_STATE(list_gemma4a_state_slots)
OG_LEFT_OUT_STATE(list_moshi_state_slots)
OG_LEFT_OUT_STATE(list_zonos3_gen_state_slots)
OG_LEFT_OUT_STATE(list_voxcpm2_state_slots)
OG_LEFT_OUT_STATE(list_fish_rt_a_state_slots)
OG_LEFT_OUT_STATE(list_vibevoice_asr_state_slots)

//
// audio
//

#define OG_LEFT_OUT_AUDIO_SETUP(type) \
    void type::initialize() { left_out(#type); }
#define OG_LEFT_OUT_AUDIO(type) \
    bool type::process(const float *, size_t, std::vector<mtmd_audio_mel> &, bool) const { left_out(#type); }

OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_whisper)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_whisper)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_muse_spark_audio)
OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_conformer)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_conformer)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_d1omni)
OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_lfm3a)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_lfm3a)
OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_granite_speech)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_granite_speech)
OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_gemma4a)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_gemma4a)
OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_gemma4ua)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_gemma4ua)
OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_qwen3a)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_qwen3a)
OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_dots3note)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_dots3note)
OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_mimo_audio)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_mimo_audio)
OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_qwen3tts_spk)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_qwen3tts_spk)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_pockettts)
OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_chatterbox_ref)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_chatterbox_ref)
OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_parakeet)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_parakeet)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_nemotron_transcribe)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_fish_rt)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_spk_ref)
OG_LEFT_OUT_AUDIO_SETUP(mtmd_audio_preprocessor_zonos3_spk)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_zonos3_spk)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_higgs_audio)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_cohere_asr_v2)
OG_LEFT_OUT_AUDIO(mtmd_audio_preprocessor_vibevoice_asr)

mtmd_audio_preproc_out mtmd_audio_preprocessor::preprocess(const float *, size_t) const { left_out("audio input"); }
bool mtmd_audio_preprocessor::compute(mtmd_audio_preproc_out &) const { left_out("audio input"); }

void mtmd_audio_cache::fill_sin_cos_table(uint32_t) { left_out("audio input"); }
void mtmd_audio_cache::fill_hann_window(uint32_t, bool) { left_out("audio input"); }
void mtmd_audio_cache::fill_mel_filterbank_matrix(int64_t, int64_t, int, float, float, bool, float, bool) { left_out("audio input"); }
void mtmd_audio_log_mel_frame(const mtmd_audio_cache &, const float *, int, int, float *) { left_out("audio input"); }

mtmd_audio_streaming_istft::mtmd_audio_streaming_istft(int, int) { left_out("speech generation"); }
void mtmd_audio_streaming_istft::reset() { left_out("speech generation"); }
std::vector<float> mtmd_audio_streaming_istft::process_frame(const float *) { left_out("speech generation"); }
std::vector<float> mtmd_audio_streaming_istft::flush() { left_out("speech generation"); }

void mtmd_audio_embd_pad_rows(std::vector<float> &, size_t, size_t, size_t) { left_out("audio input"); }
double mtmd_audio_vibevoice_gain(double, int64_t, double) { left_out("audio input"); }

mtmd_audio_zonos3_synth::mtmd_audio_zonos3_synth(const std::vector<float> &, const std::vector<float> &, int, int, int, int, int) {
    left_out("speech generation");
}
void mtmd_audio_zonos3_synth::push(const float *, int64_t, std::vector<float> &) { left_out("speech generation"); }
void mtmd_audio_zonos3_synth::flush(std::vector<float> &) { left_out("speech generation"); }
