//
//  LlamaCppWrapper.h
//  Plan DZ P1 — the only surface of the vendored llama.cpp engine that Swift is allowed to see.
//
//  Everything here is C. llama.cpp's own headers are C too, but the library behind them is C++
//  with types whose layout and lifetime rules change between releases; letting those cross into
//  Swift would make every engine bump an app-wide source break. So the whole engine is reachable
//  only through the handful of opaque handles and plain-old-data structs below.
//
//  Conventions, applied uniformly:
//   * Every fallible call returns `OGLlamaStatus`; `OGLlamaStatusOK` is 0 and nothing else is.
//   * Calls that fill a caller-owned buffer return the number of bytes/tokens *needed* when the
//     buffer is too small, as a negative count, so the caller can size and retry. They never
//     write a NUL terminator — the count is the length.
//   * Handles are created by an `_create`/`_load` call and destroyed by exactly one matching
//     `_free`. Freeing NULL is a no-op. A context must be freed before its model.
//   * Nothing here is thread-safe. The owning actor is the synchronization.
//
#ifndef LLAMA_CPP_WRAPPER_H
#define LLAMA_CPP_WRAPPER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#pragma mark - Status

typedef int32_t OGLlamaToken;

/// Returned by the lookup calls when the thing asked for does not exist, as distinct from
/// existing and not fitting (which returns the negative size needed). A missing key and an empty
/// value are different answers and the caller has to be able to tell them apart.
#define OG_LLAMA_NOT_FOUND INT32_MIN

typedef enum OGLlamaStatus {
    OGLlamaStatusOK                  = 0,
    OGLlamaStatusInvalidArgument     = 1,
    OGLlamaStatusModelLoadFailed     = 2,
    OGLlamaStatusContextCreateFailed = 3,
    OGLlamaStatusSamplerCreateFailed = 4,
    OGLlamaStatusTokenizeFailed      = 5,
    /// `llama_decode` could not find a KV slot for the batch — the prompt does not fit.
    OGLlamaStatusContextExhausted    = 6,
    OGLlamaStatusDecodeFailed        = 7,
    /// The model carries no usable chat template under the requested name.
    OGLlamaStatusNoChatTemplate      = 8,
    OGLlamaStatusTemplateFailed      = 9,
    /// Work stopped because the context was cancelled, not because it failed.
    OGLlamaStatusCancelled           = 10,
    OGLlamaStatusAllocationFailed    = 11,
    /// A completion that does not match the model family's tool-call format (Plan MQ P2). The
    /// text is still the text; it is just not a call.
    OGLlamaStatusParseFailed         = 12,
    /// The family's grammar or its triggers could not be built for this vocabulary.
    OGLlamaStatusGrammarFailed       = 13,
    /// The vision file could not be opened or read (Plan PG P3).
    OGLlamaStatusVisionLoadFailed    = 14,
    /// The vision file is of a kind this build has no encoder for, or belongs to another model.
    OGLlamaStatusVisionUnsupported   = 15,
    /// The picture could not be prepared or encoded.
    OGLlamaStatusPictureFailed       = 16,
} OGLlamaStatus;

#pragma mark - Handles

typedef struct OGLlamaModel   OGLlamaModel;
typedef struct OGLlamaContext OGLlamaContext;
typedef struct OGLlamaSampler OGLlamaSampler;

#pragma mark - Runtime lifecycle

/// The engine revision this binary was built from — the `commit` in Vendor/LlamaCpp/REVISION,
/// compiled in at build time. Diagnostics report this rather than a number typed into Swift,
/// so a stale framework cannot claim to be the pinned one.
const char *og_llama_engine_revision(void);

/// The release tag that revision belongs to (e.g. "v0.3.0").
const char *og_llama_engine_tag(void);

/// Idempotent. Initializes the ggml backends and silences the engine's stderr logging (see
/// `og_llama_set_logging_enabled`). Safe to call from any thread; internally serialized.
void og_llama_runtime_init(void);

/// Releases process-wide engine state. Only meaningful once every model and context is freed.
void og_llama_runtime_shutdown(void);

/// True when this binary was built with the Metal backend compiled in. It says nothing about
/// whether Metal will actually run on the current device — a simulator answers true here and
/// still falls back to CPU.
bool og_llama_metal_compiled_in(void);

/// The engine logs model paths and tensor names to stderr by default. That is device-log egress
/// nobody asked for, so it is off unless a developer turns it on. Off by default.
void og_llama_set_logging_enabled(bool enabled);

#pragma mark - Model lifecycle

typedef enum OGLlamaLoadMode {
    OGLlamaLoadModeAuto      = 0,
    OGLlamaLoadModeMmap      = 1,
    OGLlamaLoadModeMmapMlock = 2,
    OGLlamaLoadModeNone      = 3,
} OGLlamaLoadMode;

typedef struct OGLlamaModelOptions {
    /// Layers to place on the GPU. Negative means all of them.
    int32_t n_gpu_layers;
    OGLlamaLoadMode load_mode;
    /// Load metadata and vocabulary only. Used to inspect a candidate file without paying for
    /// its weights.
    bool vocab_only;
    /// Validate tensor data while loading. Slower; catches a corrupt download.
    bool check_tensors;
    /// Never touch the GPU: no Metal device is given to the model, so none of its work, nor any
    /// context's made from it, can reach one. iOS ends a process that uses Metal in the background,
    /// and `n_gpu_layers = 0` alone still hands the GPU large batches. Overrides `n_gpu_layers`.
    bool cpu_only;
} OGLlamaModelOptions;

/// Conservative defaults: all layers on the GPU, mmap, full load, no tensor validation.
OGLlamaModelOptions og_llama_model_options_default(void);

/// Called during load with progress in [0, 1]. Return false to abort the load — that is the
/// only way to cancel a load already in flight, and it makes `og_llama_model_load` return
/// `OGLlamaStatusCancelled`.
typedef bool (*OGLlamaProgressCallback)(float progress, void *user_data);

OGLlamaStatus og_llama_model_load(const char *path,
                                  const OGLlamaModelOptions *options,
                                  OGLlamaProgressCallback progress,
                                  void *progress_user_data,
                                  OGLlamaModel **out_model);

void og_llama_model_free(OGLlamaModel *model);

#pragma mark - Model metadata

int64_t og_llama_model_parameter_count(const OGLlamaModel *model);
int64_t og_llama_model_size_bytes(const OGLlamaModel *model);
/// Context length the model was trained for. The runtime clamps to this, never above it.
int32_t og_llama_model_train_context_length(const OGLlamaModel *model);
int32_t og_llama_model_vocabulary_size(const OGLlamaModel *model);
bool    og_llama_model_has_decoder(const OGLlamaModel *model);

/// Free-form description ("llama 8B Q4_K - Medium"). Returns bytes written, or the negative
/// count needed when `capacity` is too small.
int32_t og_llama_model_description(const OGLlamaModel *model, char *buffer, int32_t capacity);

/// Number of GGUF key/value metadata entries.
int32_t og_llama_model_metadata_count(const OGLlamaModel *model);
/// Metadata key at `index`. Returns bytes written, or the negative count needed.
int32_t og_llama_model_metadata_key_at(const OGLlamaModel *model, int32_t index,
                                       char *buffer, int32_t capacity);
/// Value for `key`. Returns bytes written, the negative count needed, or `OG_LLAMA_NOT_FOUND`
/// when the key is absent — callers must treat absent as absent, never as an empty string.
int32_t og_llama_model_metadata_value(const OGLlamaModel *model, const char *key,
                                      char *buffer, int32_t capacity);

/// The chat template embedded in the model, by GGUF template name (`name` may be NULL for the
/// default). Returns bytes written, the negative count needed, or `OG_LLAMA_NOT_FOUND` when the
/// model carries none. Plan DZ treats the embedded template as authoritative, so this is the
/// load-time gate: no template, no chat.
int32_t og_llama_model_chat_template(const OGLlamaModel *model, const char *name,
                                     char *buffer, int32_t capacity);

#pragma mark - Vocabulary and tokenization

OGLlamaToken og_llama_token_bos(const OGLlamaModel *model);
OGLlamaToken og_llama_token_eos(const OGLlamaModel *model);
OGLlamaToken og_llama_token_eot(const OGLlamaModel *model);
/// End-of-generation: EOS, EOT, or any other terminator this vocabulary defines. Generation
/// stops on this, not on EOS alone.
bool og_llama_token_is_eog(const OGLlamaModel *model, OGLlamaToken token);
bool og_llama_vocab_adds_bos(const OGLlamaModel *model);

/// Tokenizes `text` (`length` bytes, not NUL-terminated). Returns the token count written, or
/// the negative count needed when `capacity` is too small.
int32_t og_llama_tokenize(const OGLlamaModel *model,
                          const char *text, int32_t length,
                          bool add_special, bool parse_special,
                          OGLlamaToken *tokens, int32_t capacity);

/// One token's bytes. These are bytes, not characters: a token can end mid-UTF-8, which is why
/// the caller accumulates before decoding a string.
int32_t og_llama_token_to_piece(const OGLlamaModel *model, OGLlamaToken token,
                                char *buffer, int32_t capacity, bool render_special);

int32_t og_llama_detokenize(const OGLlamaModel *model,
                            const OGLlamaToken *tokens, int32_t token_count,
                            char *buffer, int32_t capacity,
                            bool remove_special, bool render_special);

#pragma mark - Chat template application

typedef struct OGLlamaChatMessage {
    const char *role;     ///< NUL-terminated, e.g. "system", "user", "assistant".
    const char *content;  ///< NUL-terminated.
} OGLlamaChatMessage;

/// Renders `messages` through `template_text`. Returns bytes written, or the negative count
/// needed when `capacity` is too small. `add_assistant` appends the assistant turn's opening
/// tokens, which is what you want for generation and not what you want for measurement.
int32_t og_llama_chat_apply_template(const char *template_text,
                                     const OGLlamaChatMessage *messages, size_t message_count,
                                     bool add_assistant,
                                     char *buffer, int32_t capacity);

#pragma mark - Context lifecycle

typedef struct OGLlamaContextOptions {
    /// 0 means "take the model's trained length".
    uint32_t n_ctx;
    /// Logical batch: the largest token count a single decode call may carry.
    uint32_t n_batch;
    /// Physical batch: the largest chunk the backend processes at once.
    uint32_t n_ubatch;
    int32_t  n_threads;
    int32_t  n_threads_batch;
    /// Keep the KV cache on the GPU. Off trades speed for headroom on a memory-tight device.
    bool     offload_kqv;
    /// Flash attention: -1 auto, 0 off, 1 on.
    int32_t  flash_attention;
} OGLlamaContextOptions;

OGLlamaContextOptions og_llama_context_options_default(void);

OGLlamaStatus og_llama_context_create(OGLlamaModel *model,
                                      const OGLlamaContextOptions *options,
                                      OGLlamaContext **out_context);

void og_llama_context_free(OGLlamaContext *context);

uint32_t og_llama_context_length(const OGLlamaContext *context);
uint32_t og_llama_context_batch_size(const OGLlamaContext *context);

/// Drops the whole KV cache.
void og_llama_context_clear_memory(OGLlamaContext *context);

/// Keeps the first `keep_tokens` positions of the KV cache and drops the rest, so a prompt that
/// starts the way the last one did is prefilled only from where they differ (Plan MQ H3). Returns
/// the positions actually kept: `keep_tokens`, or 0 when the cache cannot be cut back there (a
/// sliding-window cache that has dropped early cells, a recurrent model's state) — the cache is
/// then cleared, and the caller prefills from the start. `keep_tokens <= 0` clears it.
int32_t og_llama_context_keep_prefix(OGLlamaContext *context, int32_t keep_tokens);

#pragma mark - Prefix snapshots (Plan MQ, for a cache that cannot be cut back)

/// A copy of sequence 0's whole state (its KV cells and, on a recurrent or hybrid model, its
/// recurrent state) at one moment, held in host memory. Bytes only: it names no token or text.
typedef struct OGLlamaStateSnapshot OGLlamaStateSnapshot;

/// Whether `og_llama_context_keep_prefix` can ever keep anything for this model: false for a
/// recurrent or hybrid model (Qwen 3.5), whose state cannot be cut back to an earlier position.
bool og_llama_model_memory_can_trim(const OGLlamaModel *model);

/// Copies sequence 0's state. `OGLlamaStatusAllocationFailed` when it would take more than
/// `max_bytes` (<= 0: no limit) or cannot be allocated; nothing is handed back then.
OGLlamaStatus og_llama_state_snapshot_save(OGLlamaContext *context, int64_t max_bytes,
                                           OGLlamaStateSnapshot **out_snapshot);
/// The snapshot's size in bytes.
int64_t og_llama_state_snapshot_size(const OGLlamaStateSnapshot *snapshot);
/// Replaces sequence 0's state with the snapshot's. On failure the sequence is cleared and
/// `OGLlamaStatusDecodeFailed` returned, so the caller prefills from the start. The logits of the
/// snapshot's last token are not part of it: decode at least one token before sampling.
OGLlamaStatus og_llama_state_snapshot_restore(OGLlamaContext *context,
                                              const OGLlamaStateSnapshot *snapshot);
void og_llama_state_snapshot_free(OGLlamaStateSnapshot *snapshot);

#pragma mark - Cancellation

/// Cancellation is a flag on the context, not a callback Swift has to vend. Setting it makes an
/// in-flight `og_llama_decode` abort at the next ggml graph boundary and return
/// `OGLlamaStatusCancelled`, and makes every subsequent decode/sample refuse immediately until
/// it is cleared.
void og_llama_context_set_cancelled(OGLlamaContext *context, bool cancelled);
bool og_llama_context_is_cancelled(const OGLlamaContext *context);

#pragma mark - Decode

/// Decodes `token_count` tokens at positions [`position`, `position` + `token_count`) in
/// sequence 0. The caller partitions the prompt into chunks no larger than
/// `og_llama_context_batch_size` and checks cancellation between chunks.
///
/// `want_logits_for_last` requests logits for the final token only — the sampler needs them for
/// the token it is about to produce, and asking for the whole batch's logits wastes the memory
/// of an entire vocabulary row per token.
OGLlamaStatus og_llama_decode(OGLlamaContext *context,
                              const OGLlamaToken *tokens, int32_t token_count,
                              int32_t position,
                              bool want_logits_for_last);

/// Blocks until every scheduled accelerator command has retired. Required before tearing down a
/// context or model after a cancellation: Metal work outlives the call that queued it, and
/// freeing underneath it is a use-after-free on the GPU's timeline.
void og_llama_context_synchronize(OGLlamaContext *context);

#pragma mark - Sampling

typedef struct OGLlamaSamplerOptions {
    /// Fixed seeds are how generation is made reproducible in tests.
    uint32_t seed;
    /// <= 0 selects greedy decoding and ignores top_k/top_p/min_p.
    float    temperature;
    int32_t  top_k;
    float    top_p;
    float    min_p;
    /// 0 disables the repetition penalty entirely.
    int32_t  penalty_last_n;
    float    penalty_repeat;
    float    penalty_frequency;
    float    penalty_presence;
} OGLlamaSamplerOptions;

OGLlamaSamplerOptions og_llama_sampler_options_default(void);

OGLlamaStatus og_llama_sampler_create(const OGLlamaModel *model,
                                      const OGLlamaSamplerOptions *options,
                                      OGLlamaSampler **out_sampler);

void og_llama_sampler_free(OGLlamaSampler *sampler);

/// Forgets the penalty history without rebuilding the chain.
void og_llama_sampler_reset(OGLlamaSampler *sampler);

/// Samples one token from the logits of the decoded token at `logit_index` (-1 = the last one),
/// and accepts it into the sampler's history. Writes `OGLlamaStatusCancelled` and leaves
/// `*out_token` untouched when the context is cancelled.
OGLlamaStatus og_llama_sampler_sample(OGLlamaSampler *sampler, OGLlamaContext *context,
                                      int32_t logit_index, OGLlamaToken *out_token);

/// Accepts a token the caller chose (a forced prefix, a replayed turn) into the penalty history.
void og_llama_sampler_accept(OGLlamaSampler *sampler, OGLlamaToken token);

#pragma mark - Chat templates, tool calls and their grammar (Plan MQ P2)

// llama.cpp's `common/chat`, behind JSON text. It recognises the model family from its chat
// template, renders a conversation with its tools in that family's own format, builds the grammar
// that constrains a call once the family's call opener appears, and parses a completion
// back into content and calls. Implemented in LlamaCppChat.mm. Strings these calls hand back are
// heap copies the caller releases with `og_llama_string_free`; on failure nothing is handed back,
// and no status carries a message, so no prompt or reply text can leak through an error.

typedef struct OGLlamaChatTemplates OGLlamaChatTemplates;
typedef struct OGLlamaChatParser    OGLlamaChatParser;

void og_llama_string_free(char *string);

/// Whether `catch (const std::exception &)` catches a libc++ `std::runtime_error` in this image.
/// llama.cpp's chat code relies on it internally (its template capability probe and its automatic
/// parser catch what a probe render throws). Found false in the app 2026-11-24: another vendored
/// static library defines its own `std::exception` typeinfo, which the image's catch clauses bind
/// to. The families with their own handlers (Gemma 4, Qwen 3.5) render either way; a template that
/// needs the automatic parser then fails to render, and the GGUF backend falls back.
bool og_llama_runtime_catches_standard_exceptions(void);

/// The model's own chat templates (its default and, when the file carries one, its `tool_use`
/// variant). `OGLlamaStatusNoChatTemplate` when the model embeds none.
OGLlamaStatus og_llama_chat_templates_from_model(const OGLlamaModel *model,
                                                 OGLlamaChatTemplates **out_templates);

/// Templates from Jinja source, with no model — what the tests render through. `bos_token` and
/// `eos_token` are the texts the template's `bos_token`/`eos_token` variables expand to.
OGLlamaStatus og_llama_chat_templates_from_source(const char *source,
                                                  const char *bos_token,
                                                  const char *eos_token,
                                                  OGLlamaChatTemplates **out_templates);

void og_llama_chat_templates_free(OGLlamaChatTemplates *templates);

/// Renders a request (Plan MQ P2; the `parser` key went with v1.0.0, whose parser has no text form):
///   {"messages": [OpenAI-style messages, tool calls and `tool` results included],
///    "tools": [OpenAI-style function specs], "tool_choice": "auto" | "required" | "none",
///    "parallel_tool_calls": bool, "enable_thinking": bool, "add_generation_prompt": bool,
///    "reasoning_format": "auto" | "none", "now": seconds since 1970 (optional)}
/// into:
///   {"prompt", "format", "format_name", "grammar", "grammar_lazy", "grammar_triggers": [{"type",
///    "value"}], "preserved_tokens", "additional_stops", "generation_prompt",
///    "reasoning_format", "supports_thinking", "tools_rendered"}.
OGLlamaStatus og_llama_chat_render(const OGLlamaChatTemplates *templates,
                                   const char *request_json,
                                   char **out_json);

/// A parser for the completions of one request: `request_json` is the request that was rendered
/// (the same JSON `og_llama_chat_render` took). It is rendered again here, because llama.cpp
/// v1.0.0 keeps the family's parser only in memory. Templates made from a model give a parser that
/// reads the family's markers by token id; free it before the model.
OGLlamaStatus og_llama_chat_parser_create(const OGLlamaChatTemplates *templates,
                                          const char *request_json,
                                          OGLlamaChatParser **out_parser);
void og_llama_chat_parser_free(OGLlamaChatParser *parser);

/// Parses `length` bytes of completion into {"content", "reasoning_content", "tool_calls":
/// [{"name", "arguments" (JSON text), "id"}]}. `partial` reads an unfinished completion, for a
/// streamed preview. `OGLlamaStatusParseFailed` when the text does not match the family's format:
/// it is never a call.
OGLlamaStatus og_llama_chat_parse(const OGLlamaChatParser *parser,
                                  const char *text, int32_t length,
                                  bool partial,
                                  char **out_json);

/// Puts a render's grammar on the sampler: from then on a token that would break a call the model
/// has started is redrawn under the grammar. A render with no grammar clears it.
/// `og_llama_sampler_reset` rewinds it, with the chain, to the start of the reply.
OGLlamaStatus og_llama_sampler_set_chat_grammar(OGLlamaSampler *sampler,
                                                const OGLlamaModel *model,
                                                const char *render_json);
void og_llama_sampler_clear_grammar(OGLlamaSampler *sampler);

#pragma mark - Pictures (Plan PG P3)

// llama.cpp's picture library (`tools/mtmd`, the part Vendor/LlamaCpp/vision builds), implemented in
// LlamaCppVision.mm. The app decodes a photo itself and hands over RGB bytes. One photo turn is:
// load the vision file, build the prompt from the rendered text and the pictures, decode its text
// chunks with `og_llama_decode` and its picture chunks with the two calls below, sample as for any
// turn, and free prompt then vision. `og_llama_context_set_cancelled` stops all of it.

typedef struct OGLlamaVision       OGLlamaVision;
typedef struct OGLlamaVisionPrompt OGLlamaVisionPrompt;

typedef struct OGLlamaVisionOptions {
    /// Off keeps the encoder on the CPU. Must be off for a model loaded with `cpu_only`.
    bool use_gpu;
    /// 0 keeps the library's default.
    int32_t n_threads;
    /// The most tokens one picture may become; the library shrinks the picture to fit. 0 keeps the
    /// model's own limit, which can be more than a phone's whole context.
    int32_t max_picture_tokens;
    /// The text in a prompt that stands for the next picture. NULL keeps the library's default. The
    /// app passes one no message can contain.
    const char *marker;
} OGLlamaVisionOptions;

typedef struct OGLlamaPicture {
    uint32_t width;
    uint32_t height;
    /// `width * height * 3` bytes, RGBRGB…, rows from the top, no padding.
    const uint8_t *rgb;
} OGLlamaPicture;

/// The projector type a vision file names ("qwen3vl_merger", "gemma4v"), read from its header alone.
/// The buffer convention is the metadata calls'. `OG_LLAMA_NOT_FOUND` when the file cannot be read
/// or carries no vision encoder.
int32_t og_llama_vision_projector_type(const char *path, char *buffer, int32_t capacity);

/// Whether this build has the encoder for a projector type.
bool og_llama_vision_supports_projector(const char *projector_type);

/// Bytes the vision file will hold once loaded and working, weights and compute buffers, without
/// loading it. 0 when it cannot be told.
int64_t og_llama_vision_memory_bytes(const char *path, const OGLlamaVisionOptions *options);

/// Loads a vision file for `context`'s model. Refuses, without loading, a projector this build has
/// no encoder for. The context must outlive the handle: its cancel flag is the handle's.
OGLlamaStatus og_llama_vision_load(const char *path,
                                   OGLlamaContext *context,
                                   const OGLlamaVisionOptions *options,
                                   OGLlamaVision **out_vision);
void og_llama_vision_free(OGLlamaVision *vision);

/// Splits a rendered prompt at its markers into text and picture chunks. The library adds the
/// model's own begin and end tokens around each picture. `OGLlamaStatusInvalidArgument` when the
/// markers and the pictures do not match in number.
OGLlamaStatus og_llama_vision_prompt_create(const OGLlamaVision *vision,
                                            const char *text, int32_t length,
                                            bool add_special,
                                            const OGLlamaPicture *pictures, int32_t picture_count,
                                            OGLlamaVisionPrompt **out_prompt);
void og_llama_vision_prompt_free(OGLlamaVisionPrompt *prompt);

int32_t og_llama_vision_prompt_chunk_count(const OGLlamaVisionPrompt *prompt);
bool    og_llama_vision_prompt_chunk_is_picture(const OGLlamaVisionPrompt *prompt, int32_t index);
/// Cells the chunk takes in the cache.
int32_t og_llama_vision_prompt_chunk_token_count(const OGLlamaVisionPrompt *prompt, int32_t index);
/// Positions the chunk advances by: fewer than its tokens for a picture on Qwen, the same elsewhere.
int32_t og_llama_vision_prompt_chunk_position_count(const OGLlamaVisionPrompt *prompt, int32_t index);
/// A text chunk's tokens; the buffer convention is `og_llama_tokenize`'s.
int32_t og_llama_vision_prompt_chunk_tokens(const OGLlamaVisionPrompt *prompt, int32_t index,
                                            OGLlamaToken *buffer, int32_t capacity);

/// Runs the encoder over a picture chunk. The result is held by the vision handle until the next.
OGLlamaStatus og_llama_vision_encode(OGLlamaVision *vision, const OGLlamaVisionPrompt *prompt,
                                     int32_t index);

/// Decodes the picture just encoded into the context at `position`, a batch at a time.
OGLlamaStatus og_llama_vision_decode(OGLlamaVision *vision, const OGLlamaVisionPrompt *prompt,
                                     int32_t index, int32_t position);

#ifdef __cplusplus
}
#endif

#endif /* LLAMA_CPP_WRAPPER_H */
