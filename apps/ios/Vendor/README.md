# Vendored third-party code

| Directory | Upstream | Version | Licence | What is kept |
|---|---|---|---|---|
| `draco/` | https://github.com/google/draco | 1.5.7 | Apache 2.0 (`draco/LICENSE`) | Decoder-only sources (the CMake `draco_decoder_src` lists minus the Emscripten glue) plus the headers they need. `src/draco/draco_features.h` is hand-written in place of the CMake-generated file. |
| `meshoptimizer/` | https://github.com/zeux/meshoptimizer | 0.22 | MIT (`meshoptimizer/LICENSE.md`) | `vertexcodec.cpp`, `indexcodec.cpp`, `vertexfilter.cpp`, `meshoptimizer.h` — the decoders used by `EXT_meshopt_compression`. |

The sources are unmodified. They are compiled straight into the CarWash target; the C bridge is
`CarWash/Engine/Bridge/MeshDecoders.{h,mm}`.
