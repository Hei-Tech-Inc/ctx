package shortcuts

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

type out struct{ lines []string }

func (o *out) Success(s string) { o.lines = append(o.lines, "✓ "+s) }
func (o *out) Warn(s string)    { o.lines = append(o.lines, "! "+s) }
func (o *out) Dim(s string)     { o.lines = append(o.lines, s) }

func sandbox(t *testing.T) (home, ctxDir string) {
	t.Helper()
	home = t.TempDir()
	ctxDir = filepath.Join(home, ".ctx")
	if err := os.MkdirAll(filepath.Join(ctxDir, "profiles"), 0o700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("HOME", home)
	t.Setenv("SHELL", "/bin/zsh")
	t.Setenv("PATH", t.TempDir())
	t.Setenv("CTX_BIN_PATH", "/opt/ctx/bin/ctx")
	return home, ctxDir
}

func addProfile(t *testing.T, ctxDir, name, wd string) {
	t.Helper()
	body := "PROFILE_NAME=" + name + "\nWORK_DIR=" + wd + "\n"
	if err := os.WriteFile(filepath.Join(ctxDir, "profiles", name+".conf"), []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestSkipReason(t *testing.T) {
	sandbox(t)
	for _, c := range []struct{ name, wd, want string }{
		{"acme", "/w/acme", ""},
		{"acme", "", "it has no workspace folder"},
		{"acme", "rel/acme", "it has no workspace folder"},
		{"Acme", "/w/acme", "the name is not a plain command name"},
		{"cd", "/w/cd", "a command named 'cd' already exists"},
		{"acme", `/w/a"b`, "its folder path has quote or $ characters"},
		{"acme", "/w/$x", "its folder path has quote or $ characters"},
	} {
		if got := SkipReason(c.name, c.wd); got != c.want {
			t.Errorf("SkipReason(%q, %q) = %q, want %q", c.name, c.wd, got, c.want)
		}
	}
}

func TestRenderSortsAndSkips(t *testing.T) {
	home, ctxDir := sandbox(t)
	addProfile(t, ctxDir, "beta", home+"/w/beta/")
	addProfile(t, ctxDir, "acme", "~/w/acme")
	addProfile(t, ctxDir, "clone", "")
	addProfile(t, ctxDir, "test", "/w/test")
	got := Render(ctxDir, "sh")
	want := "# ctx shortcuts — written by ctx setup, rename and remove; edits are overwritten.\n" +
		"# Turn off: add shortcuts=off to " + ctxDir + "/config and delete the ctx shortcuts block from your shell rc.\n" +
		"case \":$PATH:\" in *\":/opt/ctx/bin:\"*) ;; *) PATH=\"/opt/ctx/bin:$PATH\"; export PATH ;; esac\n" +
		"alias acme='cd \"" + home + "/w/acme\"'\n" +
		"alias beta='cd \"" + home + "/w/beta\"'\n"
	if got != want {
		t.Errorf("Render sh:\n%s\nwant:\n%s", got, want)
	}
	fish := Render(ctxDir, "fish")
	if !strings.Contains(fish, "contains -- \"/opt/ctx/bin\" $PATH; or set -gx PATH \"/opt/ctx/bin\" $PATH\n") ||
		!strings.Contains(fish, "alias acme 'cd \""+home+"/w/acme\"'\n") {
		t.Errorf("Render fish:\n%s", fish)
	}
}

func TestAfterSetupAddsRCBlockOnce(t *testing.T) {
	home, ctxDir := sandbox(t)
	addProfile(t, ctxDir, "acme", home+"/w/acme")
	rc := filepath.Join(home, ".zshrc")
	if err := os.WriteFile(rc, []byte("export X=1"), 0o644); err != nil {
		t.Fatal(err)
	}
	var o out
	AfterSetup(ctxDir, "acme", &o)
	AfterSetup(ctxDir, "acme", &o)
	data, _ := os.ReadFile(rc)
	want := "export X=1\n" + Begin + "\nif [ -f \"" + ctxDir + "/shortcuts.sh\" ]; then . \"" + ctxDir + "/shortcuts.sh\"; fi\n" + End + "\n"
	if string(data) != want {
		t.Errorf("rc:\n%q\nwant:\n%q", data, want)
	}
	if len(o.lines) != 3 || !strings.HasPrefix(o.lines[0], "✓ Shortcuts added to "+rc) ||
		o.lines[2] != "✓ Shortcut: type 'acme' in a new terminal to go to "+home+"/w/acme" {
		t.Errorf("messages: %q", o.lines)
	}
	if st, err := os.Stat(filepath.Join(ctxDir, "shortcuts.sh")); err != nil || st.Mode().Perm() != 0o600 {
		t.Errorf("shortcuts.sh: %v %v", st, err)
	}
}

func TestOffAndRefresh(t *testing.T) {
	home, ctxDir := sandbox(t)
	addProfile(t, ctxDir, "acme", home+"/w/acme")
	var o out
	Refresh(ctxDir, &o) // not in use yet: nothing written
	if _, err := os.Stat(filepath.Join(ctxDir, "shortcuts.sh")); !os.IsNotExist(err) {
		t.Fatalf("Refresh wrote a file before shortcuts were in use: %v", err)
	}
	if err := os.WriteFile(filepath.Join(ctxDir, "config"), []byte("shortcuts=on\nshortcuts=off\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if !Off(ctxDir) {
		t.Fatal("Off: want true for a last shortcuts=off")
	}
	AfterSetup(ctxDir, "acme", &o)
	if _, err := os.Stat(filepath.Join(home, ".zshrc")); !os.IsNotExist(err) || len(o.lines) != 0 {
		t.Errorf("shortcuts=off still wrote: %v %q", err, o.lines)
	}
}
