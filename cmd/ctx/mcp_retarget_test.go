package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRetargetMCP(t *testing.T) {
	dir := t.TempDir()
	jsonPath := filepath.Join(dir, ".mcp.json")
	tomlPath := filepath.Join(dir, "config.toml")
	other := filepath.Join(dir, "other.json")
	write := func(p, s string) {
		t.Helper()
		if err := os.WriteFile(p, []byte(s), 0o640); err != nil {
			t.Fatal(err)
		}
	}
	write(jsonPath, `{"keep": 1, "mcpServers": {"ado": {"command": "/x/ctx-core", "args": ["mcp", "launch", "acme", "ado"]}, "own": {"command": "x", "args": ["acme"]}, "b": {"command": "/x/ctx-core", "args": ["mcp", "launch", "acmex", "ado"]}}}`)
	write(tomlPath, "# comment\n[mcp_servers.ado]\ncommand = \"/x/ctx-core\"\nargs = [\"mcp\", \"launch\", \"acme\", \"ado\"]\n[mcp_servers.b]\nargs = [\"mcp\", \"launch\", \"acmex\", \"ado\"]\n")
	write(other, `{"mcpServers": {"own": {"command": "x", "args": ["acme"]}}}`)
	var out bytes.Buffer
	if err := retargetMCP("acme", "acme-corp", []string{jsonPath, tomlPath, other}, &out); err != nil {
		t.Fatal(err)
	}
	j, _ := os.ReadFile(jsonPath)
	for _, want := range []string{`"acme-corp"`, `"keep": 1`, `"acmex"`, "\"args\": [\n        \"acme\"\n      ]"} {
		if !strings.Contains(string(j), want) {
			t.Errorf("json missing %q:\n%s", want, j)
		}
	}
	tm, _ := os.ReadFile(tomlPath)
	wantTOML := "# comment\n[mcp_servers.ado]\ncommand = \"/x/ctx-core\"\nargs = [\"mcp\", \"launch\", \"acme-corp\", \"ado\"]\n[mcp_servers.b]\nargs = [\"mcp\", \"launch\", \"acmex\", \"ado\"]\n"
	if string(tm) != wantTOML {
		t.Errorf("toml:\n%s", tm)
	}
	if st, _ := os.Stat(tomlPath); st.Mode().Perm() != 0o640 {
		t.Errorf("mode changed: %v", st.Mode())
	}
	if o, _ := os.ReadFile(other); !bytes.Equal(o, []byte(`{"mcpServers": {"own": {"command": "x", "args": ["acme"]}}}`)) {
		t.Errorf("unrelated file rewritten: %s", o)
	}
	if got := out.String(); got != "Updated "+jsonPath+"\nUpdated "+tomlPath+"\n" {
		t.Errorf("output %q", got)
	}
	write(jsonPath, "not json")
	if err := retargetMCP("acme", "b", []string{jsonPath}, &out); err == nil {
		t.Error("want an error for invalid JSON")
	}
}
