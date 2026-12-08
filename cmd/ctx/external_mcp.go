package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"syscall"

	"github.com/BurntSushi/toml"
	"github.com/Hei-Tech-Inc/ctx/internal/profile"
	"github.com/Hei-Tech-Inc/ctx/internal/resolve"
	"github.com/Hei-Tech-Inc/ctx/internal/secret"
)

type externalServer struct {
	Command string
	Args    []string
	Env     map[string]string
	Secrets map[string]string
}

var mcpName = regexp.MustCompile(`^[A-Za-z0-9_][A-Za-z0-9_.-]*$`)
var envName = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*$`)

var errMCPUsage = errors.New(strings.TrimSpace(mcpUsage))

func externalMCP(args []string, out, stderr io.Writer) int {
	if args[0] == "catalog" && len(args) == 1 {
		fmt.Fprintln(out, "ado    Azure DevOps\naws    AWS API\nazure  Azure MCP Server")
		return 0
	}
	var err error
	if args[0] == "retarget" {
		// Internal: ctx rename moves ctx's own launch entries to the new name.
		if len(args) < 4 || !mcpName.MatchString(args[1]) || !mcpName.MatchString(args[2]) {
			err = errMCPUsage
		} else {
			err = retargetMCP(args[1], args[2], args[3:], out)
		}
	} else {
		err = projectMCP(args, out)
	}
	if err != nil {
		fmt.Fprintln(stderr, "ctx mcp:", err)
		if errors.Is(err, errMCPUsage) {
			return 2
		}
		return 1
	}
	return 0
}

func projectMCP(args []string, out io.Writer) error {
	op := args[0]
	switch op {
	case "config", "connect":
		if (len(args) != 2 && !(op == "config" && len(args) == 3)) || (args[1] != "claude" && args[1] != "codex") {
			return errMCPUsage
		}
	case "list":
		if len(args) != 1 {
			return errMCPUsage
		}
	case "enable":
		if len(args) != 2 && len(args) != 3 {
			return errMCPUsage
		}
	case "launch", "disable":
		if (op == "launch" && len(args) != 3) || (op == "disable" && len(args) != 2) {
			return errMCPUsage
		}
	default:
		return errMCPUsage
	}
	dir := profile.Dir()
	cwd, err := os.Getwd()
	if err != nil {
		return err
	}
	client, err := resolve.WorkspaceOwner(cwd, dir)
	if err != nil {
		return err
	}
	if !mcpName.MatchString(client) {
		return errors.New("open a workspace owned by one ctx profile, or adopt this checkout first")
	}
	if (op == "launch" && args[1] != client) || (op == "config" && len(args) == 3 && args[2] != client) {
		return fmt.Errorf("workspace belongs to %q; requested profile differs", client)
	}
	base := filepath.Join(filepath.Dir(dir), "mcp", client)
	selected, err := profile.Load(dir, client)
	if err != nil {
		return err
	}
	if op == "disable" {
		return disablePreset(base, client, args[1], out)
	}
	servers, err := configuredServers(base, selected.SecretKeys)
	if err != nil {
		return err
	}
	switch op {
	case "enable":
		return enablePreset(base, selected, args[1:], servers, out)
	case "list":
		fmt.Fprintf(out, "Client: %s\n", client)
		if len(servers) == 0 {
			fmt.Fprintln(out, "No servers enabled. Run ctx mcp catalog.")
		}
		for _, name := range slices.Sorted(maps.Keys(servers)) {
			fmt.Fprintln(out, name)
		}
		return nil
	case "config":
		return renderMCP(out, args[1], client, servers)
	case "connect":
		return connectProject(out, cwd, args[1], client, servers)
	}
	name := args[2]
	s, ok := servers[name]
	if !ok {
		return fmt.Errorf("server %q is not configured for %q", name, client)
	}
	return s.launch(base, client, name)
}

func readExternalServers(path string, shellKeys []string) (map[string]externalServer, error) {
	var manifest struct{ Servers map[string]externalServer }
	meta, err := toml.DecodeFile(path, &manifest)
	if err != nil {
		// Parser diagnostics may quote values from the user's file.
		return nil, fmt.Errorf("cannot read or parse %s", path)
	}
	if len(meta.Undecoded()) != 0 || len(manifest.Servers) == 0 {
		return nil, errors.New("expected server definitions in [servers.NAME] with command, args, env or secrets")
	}
	for name, s := range manifest.Servers {
		if !mcpName.MatchString(name) || !filepath.IsAbs(s.Command) {
			return nil, errors.New("each server needs a valid name and an absolute executable path")
		}
		for key := range s.Env {
			if !envName.MatchString(key) || key == "HOME" || key == "PATH" {
				return nil, fmt.Errorf("invalid or reserved environment name in server %q", name)
			}
		}
		for key, ref := range s.Secrets {
			if slices.Contains(shellKeys, ref) {
				return nil, fmt.Errorf("server %q references %q which shell activation exports via SECRET_KEYS; use a dedicated MCP key and start a clean agent session", name, ref)
			}
			_, duplicate := s.Env[key]
			if duplicate || !envName.MatchString(key) || !envName.MatchString(ref) || key == "HOME" || key == "PATH" {
				return nil, fmt.Errorf("invalid or conflicting secret binding in server %q", name)
			}
		}
	}
	return manifest.Servers, nil
}

func (s externalServer) launch(base, client, name string) error {
	home, err := filepath.Abs(filepath.Join(base, "homes", name))
	if err != nil {
		return err
	}
	env := []string{"HOME=" + home, "PATH=" + filepath.Dir(s.Command) + ":/usr/bin:/bin"}
	for key, value := range s.Env {
		env = append(env, key+"="+value)
	}
	for key, ref := range s.Secrets {
		value, err := (secret.ProviderGetter{}).Get(client, ref)
		if err != nil || strings.ContainsRune(value, 0) {
			return fmt.Errorf("cannot load secret %q for profile %q", ref, client)
		}
		env = append(env, key+"="+value)
	}
	if err := os.MkdirAll(home, 0700); err != nil {
		return err
	}
	if err := os.Chdir(home); err != nil {
		return err
	}
	return syscall.Exec(s.Command, append([]string{s.Command}, s.Args...), env)
}

type mcpRegistration struct {
	Command string            `json:"command" toml:"command"`
	Args    []string          `json:"args" toml:"args"`
	Env     map[string]string `json:"env,omitempty" toml:"env,omitempty"`
}

func renderMCP(out io.Writer, host, client string, servers map[string]externalServer) error {
	binary, err := os.Executable()
	if err != nil {
		return err
	}
	// Some hosts filter inherited variables. Preserve a custom ctx location
	// explicitly so a namesake profile in the default store cannot be used.
	var launchEnv map[string]string
	if custom := os.Getenv("CTX_DIR"); custom != "" {
		dir, err := filepath.Abs(custom)
		if err != nil {
			return err
		}
		launchEnv = map[string]string{"CTX_DIR": dir}
	}
	entries := make(map[string]mcpRegistration, len(servers))
	for name := range servers {
		entries[name] = mcpRegistration{Command: binary, Args: []string{"mcp", "launch", client, name}, Env: launchEnv}
	}
	if host == "codex" {
		return toml.NewEncoder(out).Encode(map[string]any{"mcp_servers": entries})
	}
	enc := json.NewEncoder(out)
	enc.SetIndent("", "  ")
	return enc.Encode(map[string]any{"mcpServers": entries})
}
