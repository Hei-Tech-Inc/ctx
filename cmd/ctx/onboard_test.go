package main

import (
	"bytes"
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/creack/pty"
)

// Exercise both real entry points with terminal stdin. Scripted (pipe) setup
// continues to follow the existing wizard and its existing contract tests.
func TestCheckoutOnboarding(t *testing.T) {
	bin, err := filepath.Abs("../../bin/ctx")
	if err != nil {
		t.Fatal(err)
	}
	for _, mode := range []string{"on", "off"} {
		t.Run(mode, func(t *testing.T) {
			home := t.TempDir()
			profileDir := filepath.Join(home, ".ctx", "profiles")
			env := []string{"HOME=" + home, "PATH=/usr/bin:/bin", "CTX_DIR=" + filepath.Dir(profileDir), "CTX_CORE=" + mode, "CTX_CORE_BIN=" + ctxCoreBin, "CTX_NO_GUM=1", "GIT_CONFIG_NOSYSTEM=1", "TERM=dumb"}
			git := func(args ...string) {
				t.Helper()
				c := exec.Command("git", args...)
				c.Env = env
				if b, err := c.CombinedOutput(); err != nil {
					t.Fatalf("git %v: %v %s", args, err, b)
				}
			}
			setup := func(dir, input string) string {
				t.Helper()
				master, slave, err := pty.Open()
				if err != nil {
					t.Fatal(err)
				}
				defer master.Close()
				defer slave.Close()
				ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
				defer cancel()
				c := exec.CommandContext(ctx, bin, "setup")
				c.Env = env
				c.Dir = dir
				c.Stdin = slave
				var buf bytes.Buffer
				c.Stdout = &buf
				c.Stderr = &buf
				if err = c.Start(); err != nil {
					t.Fatal(err)
				}
				if _, err = master.WriteString(input); err != nil {
					t.Fatal(err)
				}
				if err = c.Wait(); err != nil {
					t.Fatalf("setup: %v %s", err, &buf)
				}
				return buf.String()
			}
			repo := filepath.Join(home, "payments")
			nested := filepath.Join(repo, "api", "src")
			if err := os.MkdirAll(nested, 0700); err != nil {
				t.Fatal(err)
			}
			git("init", "-q", repo)
			git("-C", repo, "config", "user.name", "Client Dev")
			git("-C", repo, "config", "user.email", "dev@hbtl.example")
			if out := setup(nested, "1\nhbtl\n\n\nn\n"); strings.Contains(out, "Scanning") {
				t.Fatal(out)
			}
			if _, err := os.Stat(profileDir); !os.IsNotExist(err) {
				t.Fatalf("declined setup created profiles: %v", err)
			}
			out := setup(nested, "1\nhbtl\n\n\ny\n")
			if !strings.Contains(out, "Client: hbtl") || !strings.Contains(out, "dev@hbtl.example (matched)") {
				t.Fatal(out)
			}
			git("-C", repo, "config", "user.email", "wrong@example.com")
			out = setup(nested, "1\n")
			if !strings.Contains(out, "wrong@example.com (mismatch)") || !strings.Contains(out, "Git email setting:") || strings.Contains(out, "Scanning") {
				t.Fatal(out)
			}
			second := filepath.Join(home, "other-repo")
			git("init", "-q", second)
			// Repository-controlled hints and the global active marker cannot assign ownership.
			if err := os.WriteFile(filepath.Join(second, ".ctx"), []byte("profile=hbtl\n"), 0600); err != nil {
				t.Fatal(err)
			}
			out = setup(second, "1\nn\n")
			if !strings.Contains(out, "Apply this assignment?") {
				t.Fatal(out)
			}
			if _, err := os.Stat(filepath.Join(home, ".ctx", "projects", "hbtl.gitconfig")); !os.IsNotExist(err) {
				t.Fatal("declined adoption wrote a grant")
			}
			out = setup(second, "1\ny\n")
			if !strings.Contains(out, "dev@hbtl.example (matched)") {
				t.Fatal(out)
			}
			if out = setup(second, "1\n"); !strings.Contains(out, "Client: hbtl") || strings.Contains(out, "Which client owns") {
				t.Fatal(out)
			}
		})
	}
}
