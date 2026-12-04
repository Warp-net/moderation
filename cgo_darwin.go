//go:build llama && darwin && !shared_lib

package moderation

// The pinned llama-go has no macOS link flags of its own. Its default
// (static) flags wrap the archives in -Wl,--start-group/--end-group, which
// Apple's ld rejects; its shared_lib flags list the same libraries without the
// group, and since native/lib/darwin_* holds only .a files, ld still links
// them statically (libgomp.a there is an empty stand-in for -lgomp). cgo also
// compiles llama-go's wrapper.cpp, whose llama.cpp headers need C++17 while
// Apple clang defaults to C++14. So on macOS build with
//
//	CGO_CXXFLAGS=-std=c++17 go build -tags llama,shared_lib
//
// This undefined name stops a build without the tag with a readable error
// instead of "ld: unknown options: --start-group --end-group".
var _ = onDarwinBuildWithTags_llama_shared_lib_and_CGO_CXXFLAGS_std_cxx17
