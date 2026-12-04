//go:build llama
// +build llama

package moderation

// This file makes the llama.cpp static libraries self-contained: it adds the
// in-repo native/lib/<GOOS>_<GOARCH> directory to the linker search path so
// `go build -tags llama` works with no LIBRARY_PATH / C_INCLUDE_PATH /
// LD_LIBRARY_PATH setup. native/build.sh rebuilds those directories.
//
// ${SRCDIR} is expanded by cgo to the absolute path of this package, so the
// path stays correct regardless of where the repo is checked out. The library
// names themselves (-lbinding, -lllama, ...) are declared by the llama-go
// package; here we only contribute the search directory, plus what macOS needs
// on top: llama-go's shared_lib flags (see cgo_darwin.go) leave out
// libllama-common-base, and ggml-cpu calls into Accelerate.
//
// linux/arm64 follows GOARM64: the default v8.0 links the armv8.0 baseline in
// linux_arm64_v8, which runs on any arm64 (Raspberry Pi 4 included); v8.2 and
// up link linux_arm64, whose dotprod/fp16 kernels raise SIGILL on CPUs older
// than Cortex-A76.
//
// Linkage is static (.a archives), so nothing from llama.cpp is required at
// runtime.

// #cgo linux,amd64 LDFLAGS: -L${SRCDIR}/native/lib/linux_amd64
// #cgo linux,arm64,arm64.v8.2 LDFLAGS: -L${SRCDIR}/native/lib/linux_arm64
// #cgo linux,arm64,!arm64.v8.2 LDFLAGS: -L${SRCDIR}/native/lib/linux_arm64_v8
// #cgo darwin,amd64 LDFLAGS: -L${SRCDIR}/native/lib/darwin_amd64
// #cgo darwin,arm64 LDFLAGS: -L${SRCDIR}/native/lib/darwin_arm64
// #cgo darwin LDFLAGS: -lllama-common-base -framework Accelerate
// #cgo windows,amd64 LDFLAGS: -L${SRCDIR}/native/lib/windows_amd64
import "C"
