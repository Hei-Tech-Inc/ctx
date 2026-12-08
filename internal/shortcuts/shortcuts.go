// Package shortcuts writes ~/.ctx/shortcuts.sh and shortcuts.fish: ctx's bin
// dir on PATH plus one alias per profile workspace (`acme` → cd to acme's
// WORK_DIR), sourced from one block in the shell rc. It mirrors the
// ctx_shortcuts_* functions in lib/core.sh byte for byte.
package shortcuts

import (
	"bufio"
	"bytes"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"unicode"

	"github.com/Hei-Tech-Inc/ctx/internal/atomicfile"
	"github.com/Hei-Tech-Inc/ctx/internal/ctxconfig"
	"github.com/Hei-Tech-Inc/ctx/internal/profile"
)

const (
	Begin = "# BEGIN ctx shortcuts"
	End   = "# END ctx shortcuts"
)

// Out is the subset of setup's output the shortcut messages use.
type Out interface {
	Success(string)
	Warn(string)
	Dim(string)
}

var reserved = map[string]bool{}

func init() {
	for _, n := range strings.Fields("alias and bg bind begin break builtin case cd command compgen complete continue ctx declare dirs disown do done echo elif else emulate enable end esac eval exec exit export false fc fg fi for function functions getopts hash help history if in jobs kill let local logout not or popd printf pushd pwd read readonly return select set setopt shift source suspend switch test then time times trap true type typeset ulimit umask unalias unset until wait which while") {
		reserved[n] = true
	}
}

var nameRE = regexp.MustCompile(`^[a-z0-9_][a-z0-9_-]*$`)

// Off reports shortcuts=off (last value wins) in CTX_DIR/config.
func Off(ctxDir string) bool {
	f, err := os.Open(filepath.Join(ctxDir, "config"))
	if err != nil {
		return false
	}
	defer f.Close()
	v := ""
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		if rest, ok := strings.CutPrefix(sc.Text(), "shortcuts="); ok {
			v = rest
		}
	}
	return v == "off"
}

// plain: safe inside double quotes in sh and fish.
func plain(s string) bool {
	return s != "" && !strings.ContainsAny(s, "\"$`\\'") && strings.IndexFunc(s, unicode.IsControl) < 0
}

// SkipReason says why profile name (workspace wd) gets no shortcut, or "".
func SkipReason(name, wd string) string {
	switch {
	case wd == "" || !strings.HasPrefix(wd, "/"):
		return "it has no workspace folder"
	case !nameRE.MatchString(name):
		return "the name is not a plain command name"
	case reserved[name] || onPath(name):
		return "a command named '" + name + "' already exists"
	case !plain(wd):
		return "its folder path has quote or $ characters"
	}
	return ""
}

func onPath(name string) bool {
	_, err := exec.LookPath(name)
	return err == nil
}

// WorkDir is profile name's WORK_DIR as ctx_profile_read_work_dir returns it.
func WorkDir(ctxDir, name string) string {
	p, err := profile.Load(filepath.Join(ctxDir, "profiles"), name)
	if err != nil {
		return ""
	}
	wd := p.WorkDir
	if strings.HasPrefix(wd, "~") {
		wd = os.Getenv("HOME") + wd[1:]
	}
	if wd != "/" {
		wd = strings.TrimSuffix(wd, "/")
	}
	return wd
}

// binDir is $CTX_BIN in bin/ctx: the directory of the ctx script.
func binDir() string {
	if p := os.Getenv("CTX_BIN_PATH"); p != "" {
		return filepath.Dir(p)
	}
	return ""
}

// Render returns the shortcuts file for kind "sh" or "fish".
func Render(ctxDir, kind string) string {
	var b strings.Builder
	b.WriteString("# ctx shortcuts — written by ctx setup, rename and remove; edits are overwritten.\n")
	fmt.Fprintf(&b, "# Turn off: add shortcuts=off to %s/config and delete the ctx shortcuts block from your shell rc.\n", ctxDir)
	if bin := binDir(); plain(bin) {
		if kind == "fish" {
			fmt.Fprintf(&b, "contains -- \"%s\" $PATH; or set -gx PATH \"%s\" $PATH\n", bin, bin)
		} else {
			fmt.Fprintf(&b, "case \":$PATH:\" in *\":%s:\"*) ;; *) PATH=\"%s:$PATH\"; export PATH ;; esac\n", bin, bin)
		}
	}
	names, _ := profile.List(filepath.Join(ctxDir, "profiles"))
	for _, name := range names {
		wd := WorkDir(ctxDir, name)
		if SkipReason(name, wd) != "" {
			continue
		}
		if kind == "fish" {
			fmt.Fprintf(&b, "alias %s 'cd \"%s\"'\n", name, wd)
		} else {
			fmt.Fprintf(&b, "alias %s='cd \"%s\"'\n", name, wd)
		}
	}
	return b.String()
}

// Write rewrites both shortcut files.
func Write(ctxDir string) error {
	if err := os.MkdirAll(ctxDir, 0o777); err != nil {
		return err
	}
	for _, kind := range []string{"sh", "fish"} {
		path := filepath.Join(ctxDir, "shortcuts."+kind)
		mode := func(os.FileMode, bool) os.FileMode { return 0o600 }
		if err := atomicfile.WriteThrough(path, []byte(Render(ctxDir, kind)), mode, nil); err != nil {
			return err
		}
	}
	return nil
}

// Refresh rewrites the files after a rename or remove, if shortcuts are in use.
func Refresh(ctxDir string, u Out) {
	if Off(ctxDir) || (!isFile(filepath.Join(ctxDir, "shortcuts.sh")) && !isFile(filepath.Join(ctxDir, "shortcuts.fish"))) {
		return
	}
	if Write(ctxDir) != nil {
		u.Warn("Could not update " + ctxDir + "/shortcuts.sh")
	}
}

// RC is the rc file for $SHELL, as ctx install-hook picks it, or "".
func RC() string {
	home, sh := os.Getenv("HOME"), os.Getenv("SHELL")
	switch {
	case strings.HasSuffix(sh, "/zsh"):
		return home + "/.zshrc"
	case strings.HasSuffix(sh, "/bash"):
		return home + "/.bashrc"
	case strings.HasSuffix(sh, "/fish"):
		return home + "/.config/fish/config.fish"
	}
	return ""
}

// AfterSetup is ctx_shortcuts_after_setup: refresh the files, make sure the
// rc sources them, and say how to use profile's shortcut. It never fails setup.
func AfterSetup(ctxDir, prof string, u Out) {
	if Off(ctxDir) {
		return
	}
	if Write(ctxDir) != nil {
		u.Warn("Could not write " + ctxDir + "/shortcuts.sh")
		return
	}
	wd := WorkDir(ctxDir, prof)
	if wd == "" {
		return
	}
	if reason := SkipReason(prof, wd); reason != "" {
		u.Warn("No shortcut for '" + prof + "': " + reason + ".")
		return
	}
	rc := RC()
	if rc == "" || !plain(ctxDir) {
		u.Dim("  Shortcut '" + prof + "' is in " + ctxDir + "/shortcuts.sh — source that file from your shell's startup file.")
		return
	}
	if !hasLine(rc, Begin) {
		kind := "sh"
		if strings.HasSuffix(rc, "/config.fish") {
			kind = "fish"
		}
		file := ctxDir + "/shortcuts." + kind
		if ctxconfig.BackupFile(rc) != nil {
			u.Warn("Could not back up " + rc)
		}
		_ = os.MkdirAll(filepath.Dir(rc), 0o777)
		block := fmt.Sprintf("\n%s\nif [ -f \"%s\" ]; then . \"%s\"; fi\n%s\n", Begin, file, file, End)
		if kind == "fish" {
			block = fmt.Sprintf("\n%s\ntest -f \"%s\"; and source \"%s\"\n%s\n", Begin, file, file, End)
		}
		if appendFile(rc, block) != nil {
			u.Warn("Could not add ctx shortcuts to " + rc)
			return
		}
		u.Success("Shortcuts added to " + rc + " (ctx on PATH, one command per client)")
	}
	u.Success("Shortcut: type '" + prof + "' in a new terminal to go to " + wd)
}

func hasLine(path, line string) bool {
	data, err := os.ReadFile(path)
	if err != nil {
		return false
	}
	for _, l := range bytes.Split(data, []byte("\n")) {
		if string(l) == line {
			return true
		}
	}
	return false
}

func appendFile(path, s string) error {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_APPEND|os.O_CREATE, 0o666)
	if err != nil {
		return err
	}
	if _, err = f.WriteString(s); err != nil {
		f.Close()
		return err
	}
	return f.Close()
}

func isFile(p string) bool {
	st, err := os.Stat(p)
	return err == nil && st.Mode().IsRegular()
}
