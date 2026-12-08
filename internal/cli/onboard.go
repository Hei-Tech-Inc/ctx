package cli

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"unicode"

	"github.com/Hei-Tech-Inc/ctx/internal/ctxconfig"
	"github.com/Hei-Tech-Inc/ctx/internal/profile"
	"github.com/Hei-Tech-Inc/ctx/internal/resolve"
	"github.com/Hei-Tech-Inc/ctx/internal/setup"
	"github.com/Hei-Tech-Inc/ctx/internal/tui"
)

func localGit(args ...string) string {
	out, err := exec.Command("git", args...).Output()
	if err != nil {
		return ""
	}
	return strings.TrimSuffix(string(out), "\n")
}

// Report the identity Git would use here, including repository and environment
// overrides. A saved activation in another terminal is irrelevant to this check.
func setupIdentity(t tui.Term, p *profile.Profile) {
	fmt.Fprintf(t.Out, "Client: %s\nWorkspace: %s\nExpected Git email: %s\n", p.Name, orDash(p.WorkDir), orDash(p.GitEmail))
	for _, role := range []string{"AUTHOR", "COMMITTER"} {
		ident := localGit("var", "GIT_"+role+"_IDENT")
		email := ""
		if _, tail, ok := strings.Cut(ident, "<"); ok {
			email, _, _ = strings.Cut(tail, ">")
		}
		state := "unverified"
		if email != "" && p.GitEmail != "" {
			if strings.EqualFold(email, p.GitEmail) {
				state = "matched"
			} else {
				state = "mismatch"
			}
		}
		fmt.Fprintf(t.Out, "Git %s: %s (%s)\n", role, orDash(email), state)
		if state == "mismatch" {
			fmt.Fprintf(t.Out, "Review GIT_%s_EMAIL and git config --show-origin --get user.email.\n", role)
		}
	}
	if origin := localGit("config", "--show-origin", "--get", "user.email"); origin != "" {
		fmt.Fprintln(t.Out, "Git email setting:", origin)
	}
}

// setupWorkspace returns false to continue with the original setup wizard.
func setupWorkspace(t tui.Term) (bool, error) {
	cwd, err := os.Getwd()
	if err != nil {
		return true, err
	}
	cwd, err = filepath.EvalSymlinks(cwd)
	if err != nil {
		return true, err
	}
	dir := profile.Dir()
	owner, ambiguous, err := resolve.WorkspaceMatch(cwd, dir)
	if ambiguous {
		return true, errors.New("more than one profile owns this workspace; review WORK_DIR before assigning it")
	}
	if err != nil && !os.IsNotExist(err) {
		return true, err
	}
	root := localGit("rev-parse", "--show-toplevel")
	if root != "" {
		root, err = filepath.EvalSymlinks(root)
		if err != nil {
			return true, err
		}
	}
	if root != "" && root != cwd && !strings.HasPrefix(cwd, root+string(filepath.Separator)) {
		return true, errors.New("Git checkout is outside the open folder; review Git environment overrides")
	}
	if owner == "" && root == "" {
		return false, nil
	}
	fmt.Fprintln(t.Out, "Open folder:", cwd)
	if root != "" {
		fmt.Fprintln(t.Out, "Checkout:", root)
	}
	if owner != "" {
		p, err := profile.Load(dir, owner)
		if err != nil {
			return true, err
		}
		setupIdentity(t, p)
		answer, err := t.Prompter().PickOne("What would you like to do?", []string{"Done", "Connect Claude Code here", "Connect Codex here", "Edit client settings"})
		if err != nil {
			return true, err
		}
		switch answer {
		case "Edit client settings":
			return true, continueSetup(t, "--extend", owner)
		case "Connect Claude Code here", "Connect Codex here":
			host := "claude"
			if answer == "Connect Codex here" {
				host = "codex"
			}
			bin, err := os.Executable()
			if err != nil {
				return true, err
			}
			return true, toolRunner(t, false)(bin, "mcp", "connect", host)
		}
		return true, nil
	}
	st, err := os.Lstat(filepath.Join(root, ".git"))
	if err != nil || !st.IsDir() {
		fmt.Fprintln(t.Out, "Linked worktrees and submodules cannot be adopted. Use ctx setup --scope full to configure a workspace explicitly.")
		return true, nil
	}
	names, err := profile.List(dir)
	if err != nil && !os.IsNotExist(err) {
		return true, err
	}
	const create = "Create a client for this checkout"
	const full = "Open the full setup wizard"
	choices := append([]string{}, names...)
	choices = append(choices, create, full)
	answer, err := t.Prompter().PickOne("Which client owns this checkout?", choices)
	if err != nil {
		return true, err
	}
	switch answer {
	case "":
		return true, nil
	case full:
		return true, continueSetup(t, "--scope", "full")
	case create:
		return true, createCheckoutClient(t, root)
	}
	p, err := profile.Load(dir, answer)
	if err != nil {
		return true, err
	}
	fmt.Fprintf(t.Out, "Assign checkout %s to %s. Git will include %s for this checkout.\n", root, answer, filepath.Join(os.Getenv("HOME"), ".config", "git", "ctx-"+answer))
	yes, err := t.Prompter().AskYN("Apply this assignment?", false)
	if err != nil || !yes {
		return true, err
	}
	if err := adoptCheckout(t, root, answer); err != nil {
		return true, err
	}
	setupIdentity(t, p)
	return true, nil
}

func continueSetup(t tui.Term, args ...string) error {
	if code := SetupIn(t, args); code != 0 {
		return &ExitError{Code: code}
	}
	return nil
}

func createCheckoutClient(t tui.Term, root string) error {
	if strings.ContainsAny(root, "*?[\\\"") || strings.IndexFunc(root, unicode.IsControl) >= 0 {
		return errors.New("checkout path cannot be used as a literal Git workspace")
	}
	prompt := t.Prompter()
	name, err := prompt.Ask("New client name", setup.Slug(filepath.Base(root)), "")
	if err != nil {
		return err
	}
	name = setup.Slug(name)
	if name == "" || profileExists(name) {
		return errors.New("choose a new client name; existing profiles can be selected for adoption")
	}
	in := setup.Inputs{Profile: name, Scope: "full", WorkDir: root}
	if in.GitName, err = prompt.Ask("Git author name", localGit("config", "--get", "user.name"), ""); err != nil {
		return err
	}
	if in.GitEmail, err = prompt.Ask("Git author email", localGit("config", "--get", "user.email"), ""); err != nil {
		return err
	}
	if in.GitName == "" || !setup.SensibleEmail(in.GitEmail) {
		return errors.New("a Git author name and valid email are required")
	}
	fmt.Fprintf(t.Out, "Create client %s for %s with %s <%s>. Write the profile, Git identity and conditional include; create mise.toml if absent.\n", name, root, in.GitName, in.GitEmail)
	yes, err := prompt.AskYN("Create this client?", false)
	if err != nil || !yes {
		return err
	}
	err = withSetupLock(filepath.Dir(profile.Dir()), func() error {
		if err := requireUnowned(root); err != nil {
			return err
		}
		if profileExists(name) {
			return errors.New("profile already exists")
		}
		if err := ctxconfig.InitDirs(); err != nil {
			return err
		}
		if err := setup.Backups(in); err != nil {
			return err
		}
		return setup.Write(in, termUI(t).setupOut())
	})
	if err != nil {
		return err
	}
	setupIdentity(t, &profile.Profile{Name: name, WorkDir: root, GitEmail: in.GitEmail})
	return nil
}

// Write the same checkout-specific include that ctx organize adopt uses.
// Both implementations serialize changes with the same directory lock.
func adoptCheckout(t tui.Term, root, name string) error {
	if strings.ContainsAny(root, "*?[\\") || strings.IndexFunc(root, unicode.IsControl) >= 0 {
		return errors.New("this checkout path cannot be represented as a literal Git include condition")
	}
	dir := filepath.Dir(profile.Dir())
	identity := filepath.Join(os.Getenv("HOME"), ".config", "git", "ctx-"+name)
	if !isRegular(identity) {
		return fmt.Errorf("missing Git identity for %s; use ctx setup --extend %s", name, name)
	}
	return withSetupLock(dir, func() error {
		if err := requireUnowned(root); err != nil {
			return err
		}
		file := filepath.Join(dir, "projects", name+".gitconfig")
		f, err := os.OpenFile(file, os.O_CREATE|os.O_WRONLY, 0600)
		if err != nil {
			return err
		}
		if err = f.Close(); err != nil {
			return err
		}
		run := toolRunner(t, false)
		if err := run("git", "config", "--global", "--fixed-value", "--replace-all", "include.path", file, file); err != nil {
			return err
		}
		return run("git", "config", "--file", file, "--replace-all", "includeIf.gitdir:"+root+"/.git.path", identity)
	})
}

func withSetupLock(dir string, apply func() error) error {
	base := filepath.Join(dir, "projects")
	if err := os.MkdirAll(base, 0700); err != nil {
		return err
	}
	lock := filepath.Join(base, ".organize-lock")
	if err := os.Mkdir(lock, 0700); err != nil {
		return fmt.Errorf("cannot lock checkout assignments: %w", err)
	}
	defer os.Remove(lock)
	return apply()
}

func requireUnowned(root string) error {
	info, err := os.Lstat(filepath.Join(root, ".git"))
	if err != nil || !info.IsDir() || localGit("-C", root, "rev-parse", "--is-inside-work-tree") != "true" {
		return errors.New("select an ordinary Git checkout")
	}
	owner, ambiguous, err := resolve.WorkspaceMatch(root, profile.Dir())
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	if owner != "" || ambiguous {
		return errors.New("workspace ownership changed; run ctx setup again")
	}
	return nil
}
