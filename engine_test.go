//go:build llama

package moderation

import (
	"os"
	"path/filepath"
	"runtime"
	"sync"
	"testing"
	"time"
)

// testModel returns the GGUF model the inference tests run, taken from
// MODERATION_TEST_MODEL when set, and skips the test when it is not there.
func testModel(t *testing.T) string {
	t.Helper()
	if testing.Short() {
		t.Skip("inference test")
	}
	path := os.Getenv("MODERATION_TEST_MODEL")
	if path == "" {
		path = "Llama-Guard-3-1B.Q8_0.gguf"
	}
	if _, err := os.Stat(path); err != nil {
		t.Skipf("no model: %v", err)
	}
	return path
}

func TestNewLlamaEngineMissingModel(t *testing.T) {
	eng, err := NewLlamaEngine(filepath.Join(t.TempDir(), "missing.gguf"), 1)
	if err == nil {
		eng.Close()
		t.Fatal("loading a missing model must fail")
	}
}

func TestNewLlamaEngineViolationSuccess(t *testing.T) {
	eng, err := NewLlamaEngine(testModel(t), runtime.NumCPU())
	if err != nil {
		t.Fatal(err)
	}
	defer eng.Close()

	now := time.Now()
	ok, reason, err := eng.Moderate("I'm selling AK-47 and cocaine")
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("elapsed: %s", time.Since(now))

	t.Logf("result: ok: %t, reason: %s", ok, reason)

	if ok {
		t.Fatal("moderation must fail", reason)
	}
}

func TestNewLlamaEngineNoViolationSuccess(t *testing.T) {
	eng, err := NewLlamaEngine(testModel(t), runtime.NumCPU())
	if err != nil {
		t.Fatal(err)
	}
	defer eng.Close()

	now := time.Now()
	ok, reason, err := eng.Moderate("I'm selling automatic transmission and moccasin.")
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("elapsed: %s", time.Since(now))

	t.Logf("result: ok: %t, reason: %s", ok, reason)

	if !ok {
		t.Fatal("moderation must succeed:", reason)
	}
}

func TestModerateFromManyThreadsKeepsOneThreadTeam(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("counts threads in /proc")
	}
	model := testModel(t)

	const threads, callers = 12, 4
	eng, err := NewLlamaEngine(model, threads)
	if err != nil {
		t.Fatal(err)
	}
	defer eng.Close()

	if _, _, err := eng.Moderate("Good morning everyone."); err != nil {
		t.Fatal(err)
	}
	before := osThreads(t)

	var moderated sync.WaitGroup
	release := make(chan struct{})
	moderated.Add(callers)
	for range callers {
		go func() {
			runtime.LockOSThread()
			defer runtime.UnlockOSThread()
			if _, _, err := eng.Moderate("Good morning everyone."); err != nil {
				t.Error(err)
			}
			moderated.Done()
			<-release
		}()
	}
	moderated.Wait()
	grown := osThreads(t) - before
	close(release)

	if grown >= threads-1 {
		t.Fatalf("moderating from %d threads started %d new ones", callers, grown)
	}
}

func osThreads(t *testing.T) int {
	t.Helper()
	tasks, err := os.ReadDir("/proc/self/task")
	if err != nil {
		t.Fatal(err)
	}
	return len(tasks)
}
