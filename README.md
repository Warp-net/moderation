# moderation
Is a small Go package that provides on-device content moderation for Warpnet. It runs a Llama Guard model locally through llama.cpp (via the tcpipuk/llama-go cgo binding) and classifies a piece of text as safe or unsafe, returning the violated hazard category when it isn't.

Internally it loads a GGUF model, runs inference through the model's embedded Llama Guard chat template so the safety taxonomy is applied correctly, and decodes deterministically (temperature 0, fixed seed, a short token budget — the classifier only needs to emit something like unsafe\nS9,S2). The output is parsed into a safe/unsafe verdict, and the S-codes are mapped to a human-readable reason.

It's designed to keep moderation fully self-hosted and dependency-free at runtime: no external moderation API, no network calls — the model file is the only requirement. The llama.cpp backend is gated behind a llama build tag and links the native libraries under `native/lib/<GOOS>_<GOARCH>`, so projects can compile without the heavy C dependency when moderation isn't needed.

Written in Go (with cgo), licensed under the AGPL-v3.

## Platforms

`native/lib` holds static llama.cpp archives for each supported platform, all CPU only:

| Platform | CPU baseline | Build |
|---|---|---|
| linux/amd64 | x86-64 with AVX2, FMA, F16C (Haswell+) | `go build -tags llama` |
| linux/arm64 | armv8-a, any arm64 (Cortex-A53/A72, Raspberry Pi 3 and 4) | `go build -tags llama` |
| linux/arm64 | armv8.2-a + dotprod + fp16 (Graviton2+, Ampere Altra, Cortex-A76+, Raspberry Pi 5) | `GOARM64=v8.2 go build -tags llama` |
| darwin/arm64 | Apple M1+ | `CGO_CXXFLAGS=-std=c++17 go build -tags llama,shared_lib` |
| darwin/amd64 | x86-64 with AVX2 | `CGO_CXXFLAGS=-std=c++17 go build -tags llama,shared_lib` |
| windows/amd64 | x86-64 with AVX2 | `go build -tags llama` with mingw-w64 GCC (MSYS2) |

On Linux llama.cpp uses OpenMP, so binaries need libgomp, libstdc++ and glibc at runtime. On macOS and Windows it uses its own thread pool instead.

macOS needs the extra flags because the pinned llama-go only has GNU ld link flags and compiles its wrapper with the compiler's default C++ standard; `cgo_darwin.go` explains the workaround. Windows binaries depend on the mingw-w64 runtime DLLs unless linked with `-ldflags=-extldflags=-static`. Any other platform fails to build with `noLlamaNativeLibsForThisGOOSGOARCH`.

## Rebuilding the native libraries

`native/build.sh` rebuilds them from pinned llama-go and llama.cpp (b9106) sources:

```sh
native/build.sh all                       # every platform
native/build.sh linux/arm64/v8 darwin/arm64  # or some of them
```

Linux and Windows targets build in Docker from `native/Dockerfile`, so they need only Docker; macOS targets build on a Mac with the Xcode command line tools and cmake. The linux/amd64 recipe reproduces the committed archives byte for byte.

## Tests

```sh
go test -tags llama .
```

The inference tests load the model from `MODERATION_TEST_MODEL` (default `Llama-Guard-3-1B.Q8_0.gguf` in the package directory) and are skipped when it isn't there or with `-short`.
