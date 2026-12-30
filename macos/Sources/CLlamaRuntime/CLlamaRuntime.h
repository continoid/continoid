#pragma once
#include <dlfcn.h>
#include <llama.h>

// Derive every signature from the pinned vendor headers, including structs returned by value.
// Only publish a complete table to Swift. No direct symbol references or startup dependency.
#define CONTINOID_LLAMA_FUNCTIONS(X) \
    X(log_set) \
    X(backend_init) \
    X(model_default_params) \
    X(model_load_from_file_ptr) \
    X(model_free) \
    X(context_default_params) \
    X(init_from_model) \
    X(free) \
    X(model_get_vocab) \
    X(model_chat_template) \
    X(sampler_chain_init) \
    X(sampler_chain_default_params) \
    X(sampler_chain_add) \
    X(sampler_init_greedy) \
    X(sampler_free) \
    X(sampler_reset) \
    X(sampler_sample) \
    X(memory_clear) \
    X(get_memory) \
    X(decode) \
    X(batch_get_one) \
    X(vocab_is_eog) \
    X(token_to_piece) \
    X(chat_apply_template) \
    X(tokenize)

typedef struct {
#define DECLARE(name) __typeof__(llama_##name) * _Null_unspecified name;
    CONTINOID_LLAMA_FUNCTIONS(DECLARE)
#undef DECLARE
} ContinoidLlamaAPI;

static inline bool loadLlamaAPI(void * _Nonnull handle, ContinoidLlamaAPI * _Nonnull api) {
#define RESOLVE(name) if (!(api->name = dlsym(handle, "llama_" #name))) return false;
    CONTINOID_LLAMA_FUNCTIONS(RESOLVE)
#undef RESOLVE
    return true;
}
#undef CONTINOID_LLAMA_FUNCTIONS
