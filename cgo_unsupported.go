//go:build llama && !((linux && (amd64 || arm64)) || (darwin && (amd64 || arm64)) || (windows && amd64))

package moderation

// native/lib has no llama.cpp archives for this GOOS/GOARCH; native/build.sh
// lists the targets it builds. This undefined name stops the build with a
// readable error instead of a wall of unresolved symbols from the linker.
var _ = noLlamaNativeLibsForThisGOOSGOARCH_seeNativeBuildSh
