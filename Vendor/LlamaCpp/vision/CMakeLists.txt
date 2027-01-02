# The part of llama.cpp's picture library (`tools/mtmd`) the GGUF photo path links (Plan PG P3):
# reading a vision file (mmproj), cutting a picture to size, and running the vision encoders of the
# families this app lists. Built from the same pinned checkout as the engine
# (Scripts/build-llamacpp-framework.sh passes LLAMA_SOURCE_DIR).
#
# Why a list here rather than upstream's `mtmd` target (`LLAMA_BUILD_MTMD=ON`): that target also
# carries audio input, speech generation, video, a file decoder (Wuffs), an audio decoder (miniaudio)
# and a process launcher (sheredom), none of which a photo needs. Upstream has no switch that leaves
# audio out, so it is left out here, in two steps that change none of upstream's files:
#
#   * mtmd-model-pictures.cpp compiles upstream's mtmd-model.cpp with the "has an audio encoder"
#     keys renamed, so an audio tower inside a vision file is never seen and never loaded into
#     memory (Gemma 4's vision files carry one).
#   * left-out.cpp answers for every encoder and audio front end that is not compiled. Reaching one
#     throws, and nothing should: the wrapper reads the projector type first and refuses any that is
#     not compiled here.
#
# mtmd-helper.cpp is not compiled either: it is where Wuffs, miniaudio and sheredom come in. The app
# decodes the photo itself and hands over RGB bytes; the decode loop is in LlamaCppVision.mm.
#
# To add a family: add its model source here, take its line out of left-out.cpp, and add its
# projector type to the wrapper's list. Any change here changes BUILD-INFO's options fingerprint.
cmake_minimum_required(VERSION 3.14...3.28)
project(og-llama-vision CXX)

if(NOT LLAMA_SOURCE_DIR OR NOT EXISTS "${LLAMA_SOURCE_DIR}/tools/mtmd/mtmd.cpp")
    message(FATAL_ERROR "LLAMA_SOURCE_DIR must name the pinned llama.cpp checkout")
endif()

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(OG_LLAMA_VISION_SOURCES
    mtmd.cpp
    mtmd-graph.cpp
    mtmd-image.cpp
    mtmd-subcontext.cpp
    # Qwen 3.5 and Bonsai 2. qwen3vl derives from qwen2vl.
    models/qwen2vl.cpp
    models/qwen3vl.cpp
    # Gemma 4.
    models/gemma4v.cpp
    models/gemma4uv.cpp
)
list(TRANSFORM OG_LLAMA_VISION_SOURCES PREPEND "${LLAMA_SOURCE_DIR}/tools/mtmd/")

add_library(llama-vision STATIC
    ${OG_LLAMA_VISION_SOURCES}
    mtmd-model-pictures.cpp
    left-out.cpp)
target_compile_definitions(llama-vision PRIVATE _USE_MATH_DEFINES)
target_include_directories(llama-vision PRIVATE
    "${LLAMA_SOURCE_DIR}/tools/mtmd"
    "${LLAMA_SOURCE_DIR}/include"
    "${LLAMA_SOURCE_DIR}/ggml/include")
