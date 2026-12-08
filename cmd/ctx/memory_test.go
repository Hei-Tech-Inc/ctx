package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestKnowledgeMemoryCLI(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("CTX_DIR", dir)
	t.Setenv("CTX_SECRET_PROVIDER", "file")
	for _, p := range []string{"acme", "other"} {
		writeProfile(t, dir, p, t.TempDir())
	}
	f, err := os.OpenFile(filepath.Join(dir, "profiles", "acme.conf"), os.O_WRONLY|os.O_APPEND, 0600)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = f.WriteString("SECRET_KEYS=API_KEY\n"); err != nil {
		t.Fatal(err)
	}
	f.Close()
	if err := os.MkdirAll(filepath.Join(dir, "secrets", "acme"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "secrets", "acme", "API_KEY"), []byte("fixture-secret"), 0600); err != nil {
		t.Fatal(err)
	}
	invoke := func(want int, args ...string) string {
		t.Helper()
		var out, stderr bytes.Buffer
		if got := run(append([]string{"knowledge"}, args...), &out, &stderr); got != want {
			t.Fatalf("%v: exit %d: %s", args, got, stderr.String())
		}
		return strings.TrimSpace(out.String())
	}
	if got := invoke(0, "suggestions", "acme"); !strings.HasSuffix(got, ": off") {
		t.Fatal(got)
	}
	invoke(0, "suggestions", "acme", "on")
	if got := invoke(0, "suggestions", "acme"); !strings.HasSuffix(got, ": on") {
		t.Fatal(got)
	}
	if got := invoke(0, "suggestions", "other"); !strings.HasSuffix(got, ": off") {
		t.Fatal(got)
	}
	saved := invoke(0, "remember", "acme", "handoff", "Use fixture-secret at gateway")
	if again := invoke(0, "remember", "acme", "handoff", "Use fixture-secret at gateway"); saved != again {
		t.Fatal("duplicate note ID changed")
	}
	id := strings.TrimPrefix(saved, "Remembered for acme: ")
	if got := invoke(0, "recall", "acme", "GATEWAY"); !strings.Contains(got, "<redacted>") || strings.Contains(got, "fixture-secret") || !strings.Contains(got, "Saved:") {
		t.Fatal(got)
	}
	if got := invoke(0, "recall", "other"); strings.Contains(got, id) {
		t.Fatal("cross-client recall")
	}
	invoke(1, "forget", "other", id)
	invoke(1, "forget", "acme", "../other")
	invoke(0, "forget", "acme", id)
	if got := invoke(0, "recall", "acme"); strings.Contains(got, id) {
		t.Fatal(got)
	}
}
