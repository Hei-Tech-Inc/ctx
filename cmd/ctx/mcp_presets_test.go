package main

import (
	"bytes"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestPresetSetupFromNestedProject(t *testing.T) {
	base := t.TempDir()
	t.Setenv("CTX_DIR", base)
	work := filepath.Join(base, "work")
	project := filepath.Join(work, "api", "src")
	if err := os.MkdirAll(project, 0700); err != nil {
		t.Fatal(err)
	}
	writeProfile(t, base, "hbtl", work)
	for _, cmd := range presetCommands {
		if err := os.WriteFile(filepath.Join(base, cmd), []byte("#!/bin/sh\nexit 0\n"), 0700); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("PATH", base+":"+os.Getenv("PATH"))
	run := func(ok bool, args ...string) string {
		t.Helper()
		c := exec.Command(ctxCoreBin, append([]string{"mcp"}, args...)...)
		c.Dir = project
		data, err := c.CombinedOutput()
		if (err == nil) != ok {
			t.Fatalf("%v: %v %s", args, err, data)
		}
		return string(data)
	}
	run(true, "catalog")
	if got := run(false, "enable", "azure"); !strings.Contains(got, "tenant and subscription") {
		t.Fatal(got)
	}
	conf := filepath.Join(base, "profiles", "hbtl.conf")
	prof, err := os.ReadFile(conf)
	if err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile(conf, append(prof, []byte("AZURE_TENANT=tenant\nAZURE_SUBSCRIPTION=sub\n")...), 0600); err != nil {
		t.Fatal(err)
	}
	run(true, "enable", "azure")
	azure, err := readExternalServers(filepath.Join(base, "mcp", "hbtl", "enabled", "azure.toml"), nil)
	if err != nil {
		t.Fatal(err)
	}
	if azure["azure"].Env["AZURE_TENANT_ID"] != "tenant" || azure["azure"].Secrets["AZURE_CLIENT_SECRET"] != "MCP_AZURE_CLIENT_SECRET" {
		t.Fatal("Azure identity binding missing")
	}
	run(true, "disable", "azure")
	run(true, "enable", "ado", "hbtl-org")
	run(true, "enable", "aws", "hbtl-read")
	if got := run(true, "list"); !strings.Contains(got, "hbtl\nado\naws") {
		t.Fatal(got)
	}
	for _, host := range []string{"claude", "codex"} {
		path := filepath.Join(project, ".mcp.json")
		original := `{"other":true,"mcpServers":{"existing":{"command":"existing"}}}`
		if host == "codex" {
			path = filepath.Join(project, ".codex", "config.toml")
			original = "# keep this\n[mcp_servers.existing]\ncommand='existing'\n"
		}
		if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(original), 0600); err != nil {
			t.Fatal(err)
		}
		run(true, "connect", host)
		got, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		if !bytes.Contains(got, []byte("existing")) || !bytes.Contains(got, []byte("hbtl")) || bytes.Contains(got, []byte("ADO_AUTH")) {
			t.Fatalf("bad %s registration", host)
		}
		run(true, "connect", host)
		again, err := os.ReadFile(path)
		if err != nil || !bytes.Equal(got, again) {
			t.Fatal("connect rewrote compatible entries")
		}
		conflict := bytes.ReplaceAll(got, []byte(ctxCoreBin), []byte("/other/binary"))
		if err := os.WriteFile(path, conflict, 0600); err != nil {
			t.Fatal(err)
		}
		run(false, "connect", host)
		unchanged, err := os.ReadFile(path)
		if err != nil || !bytes.Equal(conflict, unchanged) {
			t.Fatal("changed conflicting config")
		}
	}
	run(true, "disable", "ado")
	if got := run(false, "launch", "hbtl", "ado"); !strings.Contains(got, "not configured") {
		t.Fatal(got)
	}
	if got := run(true, "config", "claude"); strings.Contains(got, `"ado"`) || !strings.Contains(got, `"aws"`) {
		t.Fatal(got)
	}
}
