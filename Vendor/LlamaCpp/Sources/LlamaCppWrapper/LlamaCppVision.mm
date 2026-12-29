//
//  LlamaCppVision.mm
//  Plan PG P3 — the photo bridge declared in LlamaCppWrapper.h, over llama.cpp's `tools/mtmd`.
//
//  `mtmd` reads a model's vision file (its mmproj), cuts a picture to the size the encoder wants,
//  and turns it into embeddings that sit in the prompt where the picture was. Upstream drives it from
//  mtmd-helper.cpp, which this build leaves out because it brings a file decoder, an audio decoder
//  and a process launcher along; the one loop needed from it, decoding a picture's embeddings, is
//  written here on the engine's public batch calls.
//
//  Two rules beyond LlamaCppWrapper.mm's:
//   * The library asserts, and so ends the app, on some files it does not know. So a file is opened
//     here first, its header read, and only a projector on the list below goes any further.
//   * `catch (...)` and never `catch (const std::exception &)`: another vendored library has its own
//     copy of that type's identity, and a typed catch can miss in the app
//     (`og_llama_runtime_catches_standard_exceptions`). The library's own typed catches can miss for
//     the same reason, so what it throws may arrive here.
//
#import "LlamaCppWrapper.h"

#include "LlamaCppHandles.h"
#include "gguf.h"
#include "llama.h"
#include "llama-vision/mtmd.h"

#include <algorithm>
#include <cstring>
#include <mutex>
#include <new>
#include <string>
#include <vector>

#pragma mark - Handles

struct OGLlamaVision {
    mtmd_context *context = nullptr;
    OGLlamaContext *text = nullptr;
    std::string marker;
    /// The chunk whose embeddings the library holds, so a decode can never read another's.
    const mtmd_input_chunk *encoded = nullptr;
    int32_t nodes = 0;
};

struct OGLlamaVisionPrompt {
    mtmd_input_chunks *chunks = nullptr;
};

namespace {

/// The projectors Vendor/LlamaCpp/vision compiles an encoder for, by the name a file gives.
const char *const kProjectors[] = {
    "qwen2vl_merger",
    "qwen3vl_merger",  // Qwen 3.5, Bonsai 2
    "gemma4v",         // Gemma 4 E2B and E4B
    "gemma4uv",
};

/// How many graph nodes run between two looks at the cancel flag. Each look splits the graph, which
/// costs a GPU round trip; the encoders here run to a few hundred nodes.
constexpr int32_t kNodesPerCancelCheck = 48;

std::once_flag g_mtmd_log_once;

void prepare_library() {
    og_llama_runtime_init();
    std::call_once(g_mtmd_log_once, [] { mtmd_log_set(og_llama_engine_log, nullptr); });
}

bool is_cancelled(const OGLlamaVision *vision) {
    return vision->text != nullptr && vision->text->cancelled.load(std::memory_order_relaxed);
}

/// The scheduler asks before a node whether to stop after it, then reports the node. A false report
/// ends the graph early, which the library reads as success: callers check the flag themselves.
bool eval_callback(ggml_tensor *tensor, bool ask, void *user_data) {
    (void)tensor;
    auto *vision = static_cast<OGLlamaVision *>(user_data);
    if (ask) {
        return ++vision->nodes % kNodesPerCancelCheck == 0;
    }
    return !is_cancelled(vision);
}

bool load_progress(float progress, void *user_data) {
    (void)progress;
    return !is_cancelled(static_cast<OGLlamaVision *>(user_data));
}

std::string string_value(const gguf_context *file, const char *key) {
    const int64_t id = gguf_find_key(file, key);
    if (id < 0 || gguf_get_kv_type(file, id) != GGUF_TYPE_STRING) {
        return "";
    }
    const char *value = gguf_get_val_str(file, id);
    return value == nullptr ? "" : value;
}

/// Empty when the file cannot be read or has no vision encoder. The two keys are the library's own,
/// in its order: one name for the file, else one for the vision half of a mixed file.
std::string projector_type(const char *path) {
    gguf_init_params params{};
    params.no_alloc = true;
    params.ctx = nullptr;
    gguf_context *file = gguf_init_from_file(path, params);
    if (file == nullptr) {
        return "";
    }
    std::string type;
    const int64_t has_vision = gguf_find_key(file, "clip.has_vision_encoder");
    if (has_vision >= 0 && gguf_get_kv_type(file, has_vision) == GGUF_TYPE_BOOL &&
        gguf_get_val_bool(file, has_vision)) {
        type = string_value(file, "clip.projector_type");
        if (type.empty()) {
            type = string_value(file, "clip.vision.projector_type");
        }
    }
    gguf_free(file);
    return type;
}

bool supports(const std::string &type) {
    return std::any_of(std::begin(kProjectors), std::end(kProjectors),
                       [&type](const char *known) { return type == known; });
}

mtmd_context_params params_for(const OGLlamaVisionOptions *options) {
    mtmd_context_params params = mtmd_context_params_default();
    params.print_timings = false;
    // The warm-up encodes a blank picture to find the buffers' size. The first picture does the same.
    params.warmup = false;
    params.use_gpu = options == nullptr || options->use_gpu;
    if (options != nullptr) {
        if (options->n_threads > 0) {
            params.n_threads = options->n_threads;
        }
        if (options->max_picture_tokens > 0) {
            params.image_max_tokens = options->max_picture_tokens;
        }
        if (options->marker != nullptr && options->marker[0] != '\0') {
            params.media_marker = options->marker;
        }
    }
    return params;
}

const mtmd_input_chunk *chunk_at(const OGLlamaVisionPrompt *prompt, int32_t index) {
    if (prompt == nullptr || prompt->chunks == nullptr || index < 0 ||
        static_cast<size_t>(index) >= mtmd_input_chunks_size(prompt->chunks)) {
        return nullptr;
    }
    return mtmd_input_chunks_get(prompt->chunks, static_cast<size_t>(index));
}

const mtmd_input_chunk *picture_at(const OGLlamaVisionPrompt *prompt, int32_t index) {
    const mtmd_input_chunk *chunk = chunk_at(prompt, index);
    return chunk != nullptr && mtmd_input_chunk_get_type(chunk) == MTMD_INPUT_CHUNK_TYPE_IMAGE
        ? chunk : nullptr;
}

/// Frees the library's pictures however the call ends.
struct Bitmaps {
    std::vector<mtmd_bitmap *> all;
    ~Bitmaps() {
        for (mtmd_bitmap *bitmap : all) {
            mtmd_bitmap_free(bitmap);
        }
    }
};

/// Frees the batch, and puts causal attention back if the picture needed it off.
struct PictureBatch {
    llama_context *context;
    llama_batch_ext *batch;
    bool non_causal;

    PictureBatch(llama_context *context, bool non_causal)
        : context(context), batch(llama_batch_ext_init(context)), non_causal(non_causal) {
        if (non_causal) {
            llama_set_causal_attn(context, false);
        }
    }
    ~PictureBatch() {
        if (non_causal) {
            llama_set_causal_attn(context, true);
        }
        if (batch != nullptr) {
            llama_batch_ext_free(batch);
        }
    }
};

}  // namespace

#pragma mark - The file

int32_t og_llama_vision_projector_type(const char *path, char *buffer, int32_t capacity) {
    if (path == nullptr || capacity < 0 || (capacity > 0 && buffer == nullptr)) {
        return OG_LLAMA_NOT_FOUND;
    }
    try {
        prepare_library();
        const std::string type = projector_type(path);
        if (type.empty()) {
            return OG_LLAMA_NOT_FOUND;
        }
        const int32_t needed = static_cast<int32_t>(type.size());
        if (needed > capacity) {
            return -needed;
        }
        std::memcpy(buffer, type.data(), type.size());
        return needed;
    } catch (...) {
        return OG_LLAMA_NOT_FOUND;
    }
}

bool og_llama_vision_supports_projector(const char *projector) {
    if (projector == nullptr) {
        return false;
    }
    for (const char *known : kProjectors) {
        if (std::strcmp(known, projector) == 0) {
            return true;
        }
    }
    return false;
}

int64_t og_llama_vision_memory_bytes(const char *path, const OGLlamaVisionOptions *options) {
    if (path == nullptr) {
        return 0;
    }
    int64_t total = 0;
    try {
        prepare_library();
        if (!supports(projector_type(path))) {
            return 0;
        }
        const mtmd_memory_usage usage = mtmd_get_memory_usage(path, params_for(options));
        for (const auto &entry : usage.backend_mem_usage) {
            total += static_cast<int64_t>(entry.second);
        }
    } catch (...) {
        total = 0;
    }
    // The library swaps its log callback for the measurement, and a throw can leave it swapped.
    mtmd_log_set(og_llama_engine_log, nullptr);
    return total;
}

OGLlamaStatus og_llama_vision_load(const char *path,
                                   OGLlamaContext *context,
                                   const OGLlamaVisionOptions *options,
                                   OGLlamaVision **out_vision) {
    if (path == nullptr || context == nullptr || context->context == nullptr || out_vision == nullptr) {
        return OGLlamaStatusInvalidArgument;
    }
    *out_vision = nullptr;
    OGLlamaVision *handle = nullptr;
    try {
        prepare_library();
        const std::string type = projector_type(path);
        if (type.empty()) {
            return OGLlamaStatusVisionLoadFailed;
        }
        if (!supports(type)) {
            return OGLlamaStatusVisionUnsupported;
        }

        handle = new OGLlamaVision();
        handle->text = context;
        mtmd_context_params params = params_for(options);
        handle->marker = params.media_marker != nullptr ? params.media_marker : mtmd_default_marker();
        params.media_marker = handle->marker.c_str();
        params.cb_eval = eval_callback;
        params.cb_eval_user_data = handle;
        params.progress_callback = load_progress;
        params.progress_callback_user_data = handle;

        // The library checks the two halves' widths against each other and fails the load on a
        // mismatch, so another model's vision file ends here.
        handle->context = mtmd_init_from_file(path, llama_get_model(context->context), params);
        if (handle->context == nullptr) {
            const bool cancelled = is_cancelled(handle);
            delete handle;
            return cancelled ? OGLlamaStatusCancelled : OGLlamaStatusVisionLoadFailed;
        }
        if (!mtmd_support_vision(handle->context)) {
            og_llama_vision_free(handle);
            return OGLlamaStatusVisionUnsupported;
        }
        *out_vision = handle;
        return OGLlamaStatusOK;
    } catch (...) {
        const bool cancelled = handle != nullptr && is_cancelled(handle);
        og_llama_vision_free(handle);
        return cancelled ? OGLlamaStatusCancelled : OGLlamaStatusVisionLoadFailed;
    }
}

void og_llama_vision_free(OGLlamaVision *vision) {
    if (vision == nullptr) {
        return;
    }
    if (vision->context != nullptr) {
        mtmd_free(vision->context);
        vision->context = nullptr;
    }
    delete vision;
}

#pragma mark - The prompt

OGLlamaStatus og_llama_vision_prompt_create(const OGLlamaVision *vision,
                                            const char *text, int32_t length,
                                            bool add_special,
                                            const OGLlamaPicture *pictures, int32_t picture_count,
                                            OGLlamaVisionPrompt **out_prompt) {
    if (vision == nullptr || vision->context == nullptr || text == nullptr || length <= 0 ||
        pictures == nullptr || picture_count <= 0 || out_prompt == nullptr) {
        return OGLlamaStatusInvalidArgument;
    }
    *out_prompt = nullptr;
    OGLlamaVisionPrompt *prompt = nullptr;
    try {
        Bitmaps bitmaps;
        for (int32_t i = 0; i < picture_count; ++i) {
            const OGLlamaPicture &picture = pictures[i];
            // The library asserts on a side over 46,000; nothing near it is worth encoding.
            if (picture.rgb == nullptr || picture.width == 0 || picture.height == 0 ||
                picture.width > 16384 || picture.height > 16384) {
                return OGLlamaStatusInvalidArgument;
            }
            mtmd_bitmap *bitmap = mtmd_bitmap_init(picture.width, picture.height, picture.rgb);
            if (bitmap == nullptr) {
                return OGLlamaStatusAllocationFailed;
            }
            bitmaps.all.push_back(bitmap);
        }

        prompt = new OGLlamaVisionPrompt();
        prompt->chunks = mtmd_input_chunks_init();
        mtmd_input_text input{};
        input.text = text;
        input.text_len = static_cast<size_t>(length);
        input.add_special = add_special;
        input.parse_special = true;
        std::vector<const mtmd_bitmap *> views(bitmaps.all.begin(), bitmaps.all.end());
        const int32_t result = mtmd_tokenize(vision->context, prompt->chunks, &input,
                                             views.data(), views.size());
        if (result != 0) {
            og_llama_vision_prompt_free(prompt);
            return result == 1 ? OGLlamaStatusInvalidArgument : OGLlamaStatusPictureFailed;
        }
        for (size_t i = 0; i < mtmd_input_chunks_size(prompt->chunks); ++i) {
            if (mtmd_input_chunk_get_type(mtmd_input_chunks_get(prompt->chunks, i)) ==
                MTMD_INPUT_CHUNK_TYPE_AUDIO) {
                og_llama_vision_prompt_free(prompt);
                return OGLlamaStatusVisionUnsupported;
            }
        }
        *out_prompt = prompt;
        return OGLlamaStatusOK;
    } catch (...) {
        og_llama_vision_prompt_free(prompt);
        return OGLlamaStatusPictureFailed;
    }
}

void og_llama_vision_prompt_free(OGLlamaVisionPrompt *prompt) {
    if (prompt == nullptr) {
        return;
    }
    if (prompt->chunks != nullptr) {
        mtmd_input_chunks_free(prompt->chunks);
        prompt->chunks = nullptr;
    }
    delete prompt;
}

int32_t og_llama_vision_prompt_chunk_count(const OGLlamaVisionPrompt *prompt) {
    return prompt == nullptr || prompt->chunks == nullptr
        ? 0 : static_cast<int32_t>(mtmd_input_chunks_size(prompt->chunks));
}

bool og_llama_vision_prompt_chunk_is_picture(const OGLlamaVisionPrompt *prompt, int32_t index) {
    return picture_at(prompt, index) != nullptr;
}

int32_t og_llama_vision_prompt_chunk_token_count(const OGLlamaVisionPrompt *prompt, int32_t index) {
    const mtmd_input_chunk *chunk = chunk_at(prompt, index);
    return chunk == nullptr ? 0 : static_cast<int32_t>(mtmd_input_chunk_get_n_tokens(chunk));
}

int32_t og_llama_vision_prompt_chunk_position_count(const OGLlamaVisionPrompt *prompt, int32_t index) {
    const mtmd_input_chunk *chunk = chunk_at(prompt, index);
    return chunk == nullptr ? 0 : static_cast<int32_t>(mtmd_input_chunk_get_n_pos(chunk));
}

int32_t og_llama_vision_prompt_chunk_tokens(const OGLlamaVisionPrompt *prompt, int32_t index,
                                            OGLlamaToken *buffer, int32_t capacity) {
    const mtmd_input_chunk *chunk = chunk_at(prompt, index);
    if (chunk == nullptr || capacity < 0 || (capacity > 0 && buffer == nullptr) ||
        mtmd_input_chunk_get_type(chunk) != MTMD_INPUT_CHUNK_TYPE_TEXT) {
        return OG_LLAMA_NOT_FOUND;
    }
    size_t count = 0;
    const llama_token *tokens = mtmd_input_chunk_get_tokens_text(chunk, &count);
    const int32_t needed = static_cast<int32_t>(count);
    if (needed > capacity) {
        return -needed;
    }
    std::copy(tokens, tokens + count, buffer);
    return needed;
}

#pragma mark - Encode and decode

OGLlamaStatus og_llama_vision_encode(OGLlamaVision *vision, const OGLlamaVisionPrompt *prompt,
                                     int32_t index) {
    const mtmd_input_chunk *chunk = picture_at(prompt, index);
    if (vision == nullptr || vision->context == nullptr || chunk == nullptr) {
        return OGLlamaStatusInvalidArgument;
    }
    vision->encoded = nullptr;
    vision->nodes = 0;
    if (is_cancelled(vision)) {
        return OGLlamaStatusCancelled;
    }
    try {
        const int32_t result = mtmd_encode_chunk(vision->context, chunk);
        // Checked first: a graph the callback stopped returns success over unfinished numbers.
        if (is_cancelled(vision)) {
            return OGLlamaStatusCancelled;
        }
        if (result != 0) {
            return OGLlamaStatusPictureFailed;
        }
    } catch (...) {
        return is_cancelled(vision) ? OGLlamaStatusCancelled : OGLlamaStatusPictureFailed;
    }
    vision->encoded = chunk;
    return OGLlamaStatusOK;
}

OGLlamaStatus og_llama_vision_decode(OGLlamaVision *vision, const OGLlamaVisionPrompt *prompt,
                                     int32_t index, int32_t position) {
    const mtmd_input_chunk *chunk = picture_at(prompt, index);
    if (vision == nullptr || vision->context == nullptr || chunk == nullptr || position < 0 ||
        vision->encoded != chunk || vision->text == nullptr || vision->text->context == nullptr) {
        return OGLlamaStatusInvalidArgument;
    }
    llama_context *context = vision->text->context;
    try {
        const float *embeddings = mtmd_get_output_embd(vision->context);
        const mtmd_image_tokens *picture = mtmd_input_chunk_get_tokens_image(chunk);
        const int32_t count = static_cast<int32_t>(mtmd_input_chunk_get_n_tokens(chunk));
        const int32_t width = llama_model_n_embd_inp(llama_get_model(context));
        if (embeddings == nullptr || picture == nullptr || count <= 0 || width <= 0) {
            return OGLlamaStatusPictureFailed;
        }
        // Qwen places each part of a picture by row and column; the others count on as text does.
        const bool by_place = mtmd_decode_use_mrope(vision->context);
        const bool non_causal = mtmd_decode_use_non_causal(vision->context, chunk);
        if (non_causal && static_cast<uint32_t>(count) > llama_n_ubatch(context)) {
            // Every part must see every other, so the picture cannot be split across batches.
            return OGLlamaStatusVisionUnsupported;
        }

        PictureBatch batch(context, non_causal);
        if (batch.batch == nullptr) {
            return OGLlamaStatusAllocationFailed;
        }
        const int32_t step = static_cast<int32_t>(llama_n_batch(context));
        for (int32_t start = 0; start < count; start += step) {
            if (is_cancelled(vision)) {
                return OGLlamaStatusCancelled;
            }
            llama_batch_ext_clear(batch.batch);
            const int32_t end = std::min(start + step, count);
            for (int32_t i = start; i < end; ++i) {
                const llama_embd row{embeddings + static_cast<size_t>(i) * static_cast<size_t>(width),
                                     1, static_cast<size_t>(width)};
                const int32_t entry = llama_batch_ext_add_embd(batch.batch, /*seq_id=*/0, row);
                if (entry < 0) {
                    return OGLlamaStatusDecodeFailed;
                }
                llama_pos place[4] = {position + i, 0, 0, 0};
                if (by_place) {
                    const mtmd_decoder_pos at =
                        mtmd_image_tokens_get_decoder_pos(picture, position, static_cast<size_t>(i));
                    place[0] = static_cast<llama_pos>(at.t);
                    place[1] = static_cast<llama_pos>(at.y);
                    place[2] = static_cast<llama_pos>(at.x);
                    place[3] = static_cast<llama_pos>(at.z);
                }
                if (!llama_batch_ext_set_pos(batch.batch, entry, place)) {
                    return OGLlamaStatusDecodeFailed;
                }
            }
            const int32_t result = llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch.batch);
            if (result != 0) {
                if (is_cancelled(vision) || result == 2) {
                    return OGLlamaStatusCancelled;
                }
                return result == 1 ? OGLlamaStatusContextExhausted : OGLlamaStatusDecodeFailed;
            }
        }
        return OGLlamaStatusOK;
    } catch (...) {
        return OGLlamaStatusDecodeFailed;
    }
}
