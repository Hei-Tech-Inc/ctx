package main

import (
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/BurntSushi/toml"
)

// Exercise the actual host registrations, exec boundary, stdio and provider
// lookup with two live sessions sharing the same server and secret names.
func TestExternalMCP(t *testing.T) {
	base := t.TempDir()
	t.Setenv("CTX_DIR", base)
	t.Setenv("CTX_SECRET_PROVIDER", "file")
	t.Setenv("AWS_PROFILE", "ambient")
	t.Setenv("CTX_ACTIVE_PROFILE", "other")
	write := func(path, data string) {
		t.Helper()
		if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
	}
	workspace := func(client string) string { return filepath.Join(base, "work", client) }
	cmd := func(dir string, args ...string) *exec.Cmd {
		c := exec.Command(ctxCoreBin, append([]string{"mcp"}, args...)...)
		c.Dir = dir
		return c
	}
	manifest := `[servers.ado]
command = "/bin/sh"
args = ["-c", 'read line && printf "%s|%s|%s|%s|%s" "$line" "$HOME" "$TOKEN" "$AWS_PROFILE" "$CTX_ACTIVE_PROFILE"']
[servers.ado.secrets]
TOKEN = "ADO_TOKEN"
`
	type session struct {
		cmd    *exec.Cmd
		output *strings.Builder
		finish func() error
	}
	var sessions []session
	for _, client := range []string{"a", "b"} {
		work := workspace(client)
		writeProfile(t, base, client, work)
		write(filepath.Join(work, ".git", "HEAD"), "")
		write(filepath.Join(base, "mcp", client, "servers.toml"), manifest)
		for _, host := range []string{"claude", "codex"} {
			data, err := cmd(work, "config", host, client).CombinedOutput()
			if err != nil {
				t.Fatalf("%s: %s", err, data)
			}
			var entries map[string]map[string]mcpRegistration
			if host == "claude" {
				err = json.Unmarshal(data, &entries)
			} else {
				_, err = toml.Decode(string(data), &entries)
			}
			if err != nil {
				t.Fatal(err)
			}
			field := "mcpServers"
			if host == "codex" {
				field = "mcp_servers"
			}
			reg := entries[field]["ado"]
			if reg.Command != ctxCoreBin || reg.Env["CTX_DIR"] != base || strings.Join(reg.Args, " ") != "mcp launch "+client+" ado" || strings.Contains(string(data), "ADO_TOKEN") {
				t.Fatalf("bad registration: %s", data)
			}
		}
		write(filepath.Join(base, "secrets", client, "ADO_TOKEN"), "dummy-"+client)
		c := cmd(work, "launch", client, "ado")
		buf := new(strings.Builder)
		c.Stdout, c.Stderr = buf, buf
		in, err := c.StdinPipe()
		if err != nil {
			t.Fatal(err)
		}
		if err := c.Start(); err != nil {
			t.Fatal(err)
		}
		sessions = append(sessions, session{c, buf, func() error {
			if _, err := fmt.Fprintln(in, client); err != nil {
				return err
			}
			return in.Close()
		}})
	}
	for i, s := range sessions {
		client := []string{"a", "b"}[i]
		if err := s.finish(); err != nil {
			t.Fatal(err)
		}
		if err := s.cmd.Wait(); err != nil {
			t.Fatalf("%v: %s", err, s.output)
		}
		home := filepath.Join(base, "mcp", client, "homes", "ado")
		if got, want := s.output.String(), client+"|"+home+"|dummy-"+client+"||"; got != want {
			t.Fatalf("got %q, want %q", got, want)
		}
	}

	write(filepath.Join(workspace("b"), ".ctx"), "profile=a\n")
	for _, args := range [][]string{{"launch", "a", "ado"}, {"launch", "../a", "ado"}, {"launch", "b", "absent"}} {
		c := cmd(workspace("b"), args...)
		c.Stdin = strings.NewReader("probe\n")
		if err := c.Run(); err == nil {
			t.Fatalf("unexpected success for %v", args)
		}
	}
	if err := os.Remove(filepath.Join(base, "secrets", "a", "ADO_TOKEN")); err != nil {
		t.Fatal(err)
	}
	if out, err := cmd(workspace("a"), "launch", "a", "ado").CombinedOutput(); err == nil || !strings.Contains(string(out), "cannot load secret") {
		t.Fatalf("missing secret: %v %s", err, out)
	}
	write(filepath.Join(base, "profiles", "a.conf"), "WORK_DIR="+workspace("a")+"\nSECRET_KEYS=ADO_TOKEN\n")
	if out, err := cmd(workspace("a"), "config", "claude", "a").CombinedOutput(); err == nil || !strings.Contains(string(out), "shell activation exports") {
		t.Fatalf("shell-exported secret: %v %s", err, out)
	}
	writeProfile(t, base, "a", workspace("a"))
	for _, invalid := range []string{`[servers.ado]
command="relative"`, manifest + "BAD = '../b'\n", manifest + "[servers.ado.env]\nTOKEN = 'conflict'\n", manifest + "[typo]\nx=1\n"} {
		write(filepath.Join(base, "mcp", "a", "servers.toml"), invalid)
		if err := cmd(workspace("a"), "config", "claude", "a").Run(); err == nil {
			t.Fatalf("accepted invalid manifest: %s", invalid)
		}
	}
}
