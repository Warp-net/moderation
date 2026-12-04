#!/usr/bin/env bash
# Rebuilds the llama.cpp static archives that cgo_link.go links from
# native/lib/<goos>_<goarch>.
#
#   native/build.sh all
#   native/build.sh linux/amd64 darwin/arm64 ...
#
# linux/arm64/v8 is the armv8.0 baseline that Go links by default (GOARM64
# v8.0) and goes to native/lib/linux_arm64_v8; linux/arm64 is the armv8.2
# build that GOARM64=v8.2 and up link.
#
# linux/* and windows/* are built inside Docker from native/Dockerfile (Debian
# trixie, GCC 14), so they need only Docker; another architecture than the
# host's runs under Docker's emulation. darwin/* are built on the macOS host
# and need the Xcode command line tools and cmake.
#
# The steps mirror llama-go's `make libbinding.a BUILD_LINKAGE=static`: build
# ggml, llama and llama-common with CMake, compile wrapper.cpp into
# libbinding.a, and keep the seven archives llama-go links. Weight repacking is
# off everywhere, so the model weights stay in the reclaimable mmap'd page
# cache (see 6af5f31). linux/amd64 is the original recipe and reproduces the
# committed archives byte for byte.
set -euo pipefail

LLAMA_GO_REPO=https://github.com/tcpipuk/llama-go.git
# The tree of the module version v0.0.0-20260511172544-0690ee1ff408 that the
# Go code imports; upstream history no longer contains that hash.
LLAMA_GO_COMMIT=391ea6a57a92773c8f76cda716d3a554d99d1ac3
# llama.cpp b9106, the submodule commit of LLAMA_GO_COMMIT.
LLAMA_CPP_COMMIT=dd9280a6643d2c4931df7c9246b2f344c0a0513a

ALL_TARGETS="linux/amd64 linux/arm64 linux/arm64/v8 darwin/amd64 darwin/arm64 windows/amd64"
IMAGE=moderation-native-build

here=$(cd "$(dirname "$0")" && pwd)
cache=${MODERATION_NATIVE_CACHE:-$here/.cache}

# AVX2-class x86-64 (Haswell and newer); no AVX-512 or AVX-VNNI.
X86_FLAGS="-DGGML_AVX=ON -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON -DGGML_AVX_VNNI=OFF -DGGML_AVX512=OFF"
# Neoverse N1 / Cortex-A76 class arm64: Graviton2+, Ampere Altra, Raspberry Pi 5.
LINUX_ARM64_ARCH=armv8.2-a+dotprod+fp16
# Any arm64: Cortex-A53/A72 class, Raspberry Pi 3 and 4.
LINUX_ARM64_V8_ARCH=armv8-a

# build_tree compiles a prepared llama-go checkout ($2) for one target ($1)
# with the toolchain of the current machine and copies the archives to $3.
build_tree() {
	local target=$1 src=$2 out=$3
	local cc=cc cxx=g++ ar=ar osx_arch
	local cmake_args="-DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_CPU_REPACK=OFF -DLLAMA_CURL=OFF"
	local cxxflags="-O3 -DNDEBUG -std=c++17 -fPIC -Wall -Wextra -Wpedantic -Wcast-qual -Wno-unused-function -pthread"
	local -a extra_cmake=()

	case $target in
	linux/amd64)
		cmake_args="$cmake_args $X86_FLAGS"
		;;
	linux/arm64)
		cmake_args="$cmake_args -DGGML_CPU_ARM_ARCH=$LINUX_ARM64_ARCH"
		;;
	linux/arm64/v8)
		cmake_args="$cmake_args -DGGML_CPU_ARM_ARCH=$LINUX_ARM64_V8_ARCH"
		;;
	darwin/amd64 | darwin/arm64)
		osx_arch=${target#darwin/}
		[ "$osx_arch" = amd64 ] && osx_arch=x86_64
		cc=clang cxx=clang++
		# CPU only like everywhere else; Accelerate stays on for vDSP, which
		# is why cgo_link.go adds -framework Accelerate. AppleClang has no
		# OpenMP, so ggml uses its own thread pool. The prefix map keeps the
		# checkout path out of __FILE__ strings, as /src does in Docker.
		cmake_args="$cmake_args -DCMAKE_OSX_ARCHITECTURES=$osx_arch -DCMAKE_OSX_DEPLOYMENT_TARGET=12.0"
		cmake_args="$cmake_args -DGGML_METAL=OFF -DGGML_BLAS=OFF -DGGML_OPENMP=OFF -DLLAMA_OPENSSL=OFF"
		[ "$osx_arch" = x86_64 ] && cmake_args="$cmake_args $X86_FLAGS"
		extra_cmake=("-DCMAKE_C_FLAGS=-ffile-prefix-map=$src=/src" "-DCMAKE_CXX_FLAGS=-ffile-prefix-map=$src=/src")
		cxxflags="$cxxflags -arch $osx_arch -mmacosx-version-min=12.0 -ffile-prefix-map=$src=/src"
		export ZERO_AR_DATE=1
		;;
	windows/amd64)
		# mingw-w64 with POSIX threads, the flavour MSYS2 and the Go docs
		# use for cgo on Windows. No OpenMP, so nothing needs libgomp-1.dll.
		cc=x86_64-w64-mingw32-gcc-posix cxx=x86_64-w64-mingw32-g++-posix ar=x86_64-w64-mingw32-ar
		cmake_args="$cmake_args -DCMAKE_SYSTEM_NAME=Windows -DCMAKE_SYSTEM_PROCESSOR=x86_64"
		cmake_args="$cmake_args -DCMAKE_RC_COMPILER=x86_64-w64-mingw32-windres"
		cmake_args="$cmake_args -DGGML_OPENMP=OFF -DLLAMA_OPENSSL=OFF $X86_FLAGS"
		cxxflags=${cxxflags/-fPIC /}
		;;
	*)
		echo "unsupported target $target" >&2
		return 1
		;;
	esac

	local jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu)}

	cd "$src"
	# The tree was cloned outside the container, so its index carries stat
	# data git does not trust here; without a refresh ggml stamps its version
	# "-dirty".
	git -C llama.cpp update-index -q --refresh || true
	mkdir -p build
	# shellcheck disable=SC2086 # cmake_args is a list of words.
	(cd build && CC=$cc CXX=$cxx cmake ../llama.cpp $cmake_args "${extra_cmake[@]}" -DLLAMA_CURL=OFF)
	cmake --build build --config Release --target ggml llama -j "$jobs"
	# shellcheck disable=SC2086 # cxxflags is a list of words.
	$cxx -I./llama.cpp -I. -I./llama.cpp/common -I./common -I./llama.cpp/ggml/include \
		-I./llama.cpp/include -I./llama.cpp/vendor $cxxflags \
		-I./llama.cpp -I./llama.cpp/common -I./llama.cpp/ggml/include -I./llama.cpp/include \
		wrapper.cpp -o wrapper.o -c
	cmake --build build --config Release --target llama-common -j "$jobs"
	rm -f libbinding.a
	$ar crs libbinding.a wrapper.o

	mkdir -p "$out"
	rm -f "$out"/*.a
	cp libbinding.a build/common/libllama-common.a build/common/libllama-common-base.a \
		build/src/libllama.a "$out/"
	# ggml drops the lib prefix on Windows; -lggml still looks for libggml.a.
	local lib
	for lib in ggml ggml-base ggml-cpu; do
		if [ -f "build/ggml/src/lib$lib.a" ]; then
			cp "build/ggml/src/lib$lib.a" "$out/"
		else
			cp "build/ggml/src/$lib.a" "$out/lib$lib.a"
		fi
	done

	# llama-go links -lgomp unconditionally. Targets built without OpenMP get
	# an archive of that name with one unused symbol, so the flag resolves on
	# toolchains that ship no libgomp (Apple's, llvm-mingw) and pulls in
	# nothing on those that do.
	case $target in
	darwin/* | windows/*)
		printf 'int moderation_libgomp_stub;\n' >gomp_stub.c
		# shellcheck disable=SC2086 # cxxflags is a list of words.
		$cc ${cxxflags//-std=c++17/} -x c -c gomp_stub.c -o gomp_stub.o
		$ar crs "$out/libgomp.a" gomp_stub.o
		;;
	esac
}

fetch_sources() {
	local src=$cache/llama-go
	if [ ! -d "$src/.git" ]; then
		git clone --quiet "$LLAMA_GO_REPO" "$src"
	fi
	if ! git -C "$src" cat-file -e "$LLAMA_GO_COMMIT^{commit}" 2>/dev/null; then
		git -C "$src" fetch --quiet origin
	fi
	git -C "$src" checkout --quiet --force "$LLAMA_GO_COMMIT"
	git -C "$src" submodule update --init --force --quiet llama.cpp
	if [ "$(git -C "$src/llama.cpp" rev-parse HEAD)" != "$LLAMA_CPP_COMMIT" ]; then
		echo "llama.cpp is not at $LLAMA_CPP_COMMIT" >&2
		return 1
	fi
}

# prepare_tree copies the pinned sources into a fresh directory for one target.
# llama.cpp stays a git clone: its CMake reads the commit and build number
# (b9106-dd9280a66) from git and embeds them in the archives.
prepare_tree() {
	local dir=$1
	rm -rf "$dir"
	mkdir -p "$dir"
	(cd "$cache/llama-go" && git archive HEAD) | tar -x -C "$dir"
	rm -rf "$dir/llama.cpp"
	git clone --quiet --no-checkout "$cache/llama-go/llama.cpp" "$dir/llama.cpp"
	git -C "$dir/llama.cpp" checkout --quiet --detach "$LLAMA_CPP_COMMIT"
}

build_target() {
	local target=$1
	local name=${target//\//_}
	local tree=$cache/work/$name
	local out=$here/lib/$name

	echo "==> $target"
	prepare_tree "$tree"
	case $target in
	linux/* | windows/*)
		local platform=$target
		# Cross-compiling for Windows needs no emulation.
		[ "${target%/*}" = windows ] && platform=
		local image=$IMAGE:${platform:-native}
		image=${image//\//-}
		docker build --quiet ${platform:+--platform "$platform"} -t "$image" - <"$here/Dockerfile" >/dev/null
		mkdir -p "$out"
		docker run --rm ${platform:+--platform "$platform"} ${JOBS:+-e JOBS="$JOBS"} \
			-v "$tree:/src" -v "$out:/out" -v "$here/build.sh:/build.sh:ro" \
			"$image" bash /build.sh __tree "$target" /src /out
		;;
	darwin/*)
		if [ "$(uname -s)" != Darwin ]; then
			echo "$target must be built on macOS" >&2
			return 1
		fi
		build_tree "$target" "$tree" "$out"
		;;
	*)
		echo "unsupported target $target (supported: $ALL_TARGETS)" >&2
		return 1
		;;
	esac
	echo "==> $target: $(ls "$out" | tr '\n' ' ')"
}

main() {
	if [ "${1:-}" = __tree ]; then
		shift
		build_tree "$@"
		return
	fi
	if [ $# -eq 0 ]; then
		echo "usage: $0 all | <goos>/<goarch>... (supported: $ALL_TARGETS)" >&2
		return 2
	fi
	local targets=$*
	[ "$targets" = all ] && targets=$ALL_TARGETS

	fetch_sources
	for target in $targets; do
		(build_target "$target")
	done
}

main "$@"
