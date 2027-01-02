//
//  LlamaCppHandles.h
//  The boxes behind the C ABI's opaque handles, shared by the wrapper's implementation files
//  (LlamaCppWrapper.mm, the chat bridge LlamaCppChat.mm, Plan MQ P2, and the photo bridge
//  LlamaCppVision.mm, Plan PG P3). Private to the package:
//  it is not under include/, so neither Swift nor the app ever sees a llama.cpp type.
//
#ifndef LLAMA_CPP_HANDLES_H
#define LLAMA_CPP_HANDLES_H

#include "llama.h"

#include <atomic>
#include <vector>

/// The engine's log callback: silent unless a developer turned logging on. The picture library has
/// a logger of its own, which is given this one too.
void og_llama_engine_log(ggml_log_level level, const char *text, void *user_data);

struct OGLlamaModel {
    llama_model *model = nullptr;
    /// Loaded with no GPU device; every context made from it keeps off the GPU too.
    bool cpu_only = false;
};

struct OGLlamaContext {
    llama_context *context = nullptr;
    std::atomic<bool> cancelled{false};
};

struct OGLlamaSampler {
    llama_sampler *chain = nullptr;
    /// A tool turn's grammar (Plan MQ P2), or null. Kept beside the chain rather than in it: it is
    /// checked against the token the chain chose and applied first only when that token breaks it,
    /// the way llama.cpp's own sampler does, so a turn pays for the grammar over the whole
    /// vocabulary only when a token is redrawn.
    llama_sampler *grammar = nullptr;
    /// What a grammar over the whole reply has to have read before the first sampled token: the
    /// opening of the reply, which the template already put in the prompt. Empty for a lazy
    /// grammar. Kept because resetting the grammar takes it back to before these.
    std::vector<llama_token> grammar_opening;
};

/// Feeds `grammar_opening` to the grammar. Throws when the grammar refuses it.
inline void og_llama_sampler_read_opening(OGLlamaSampler *sampler) {
    for (const llama_token token : sampler->grammar_opening) {
        llama_sampler_accept(sampler->grammar, token);
    }
}

#endif /* LLAMA_CPP_HANDLES_H */
