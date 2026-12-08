package main

import (
	"bufio"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"

	"github.com/BurntSushi/toml"
	"github.com/Hei-Tech-Inc/ctx/internal/profile"
	"github.com/Hei-Tech-Inc/ctx/internal/secret"
	"golang.org/x/term"
)

var presetCommands = map[string]string{"ado": "mcp-server-azuredevops", "aws": "awslabs.aws-api-mcp-server", "azure": "azmcp"}

// Each enabled preset has its own file, so enabling a provider never rewrites
// the user's manifest or races with changes to other providers.
func configuredServers(base string, shellKeys []string) (map[string]externalServer, error) {
	servers := map[string]externalServer{}
	paths := []string{filepath.Join(base, "servers.toml")}
	for name := range presetCommands {
		paths = append(paths, filepath.Join(base, "enabled", name+".toml"))
	}
	for _, path := range paths {
		if _, err := os.Lstat(path); errors.Is(err, os.ErrNotExist) {
			continue
		} else if err != nil {
			return nil, err
		}
		entries, err := readExternalServers(path, shellKeys)
		if err != nil {
			return nil, err
		}
		for name, s := range entries {
			if _, ok := servers[name]; ok {
				return nil, fmt.Errorf("duplicate MCP server %q in %s", name, base)
			}
			servers[name] = s
		}
	}
	return servers, nil
}

func enablePreset(base string, p *profile.Profile, args []string, servers map[string]externalServer, out io.Writer) error {
	name := args[0]
	command, ok := presetCommands[name]
	if !ok {
		return fmt.Errorf("unknown preset %q; see ctx mcp catalog", name)
	}
	if _, ok := servers[name]; ok {
		return fmt.Errorf("%s already configured for %s; run ctx mcp connect claude or ctx mcp connect codex", name, p.Name)
	}
	bin, err := exec.LookPath(command)
	if err != nil {
		return fmt.Errorf("install %s and add it to PATH, then retry", command)
	}
	bin, err = filepath.Abs(bin)
	if err != nil {
		return err
	}
	s := externalServer{Command: bin}
	target := ""
	if len(args) == 2 {
		target = args[1]
	}
	switch name {
	case "ado":
		if target == "" {
			fmt.Fprintf(out, "Azure DevOps organization for %s: ", p.Name)
			target, err = bufio.NewReader(os.Stdin).ReadString('\n')
			if err != nil && err != io.EOF {
				return err
			}
			target = strings.TrimSpace(target)
		}
		if !mcpName.MatchString(target) {
			return errors.New("supply the Azure DevOps organization name: ctx mcp enable ado ORGANIZATION")
		}
		s.Args = []string{target, "--authentication", "pat"}
		s.Secrets = map[string]string{"PERSONAL_ACCESS_TOKEN": "ADO_AUTH"}
	case "aws":
		if target == "" {
			target = p.AWSProfile
		}
		if target == "" {
			return errors.New("supply the AWS profile name: ctx mcp enable aws PROFILE")
		}
		s.Env = map[string]string{"AWS_API_MCP_PROFILE_NAME": target, "AWS_PROFILE": target, "READ_OPERATIONS_ONLY": "true", "AWS_EC2_METADATA_DISABLED": "true"}
	case "azure":
		if target == "" {
			target = p.AzureSubscription
		}
		if target == "" || p.AzureTenant == "" {
			return errors.New("configure this client's Azure tenant and subscription first")
		}
		s.Args = []string{"server", "start", "--read-only"}
		s.Env = map[string]string{"AZURE_SUBSCRIPTION_ID": target, "AZURE_TENANT_ID": p.AzureTenant}
		s.Secrets = map[string]string{"AZURE_CLIENT_ID": "MCP_AZURE_CLIENT_ID", "AZURE_CLIENT_SECRET": "MCP_AZURE_CLIENT_SECRET"}
	}
	dir := filepath.Join(base, "enabled")
	if err := os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	f, err := os.CreateTemp(dir, ".preset-")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	err = toml.NewEncoder(f).Encode(map[string]any{"servers": map[string]externalServer{name: s}})
	closeErr := f.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	if _, err := readExternalServers(f.Name(), p.SecretKeys); err != nil {
		return err
	}
	if err := os.Link(f.Name(), filepath.Join(dir, name+".toml")); err != nil {
		return err
	}
	fmt.Fprintf(out, "Enabled %s for %s.\n", name, p.Name)
	switch name {
	case "ado":
		if term.IsTerminal(int(os.Stdin.Fd())) {
			pat, err := osTerm(out, os.Stderr).Prompter().AskSecret("Set or replace the " + p.Name + " Azure DevOps PAT (Enter to keep existing)")
			if err != nil {
				return fmt.Errorf("preset enabled; credential entry canceled")
			}
			if pat != "" {
				store, err := secret.OpenWith(secret.EffectiveProvider())
				if err != nil {
					return fmt.Errorf("preset enabled; credential store unavailable")
				}
				if err := store.Set(p.Name, "ADO_AUTH", base64.StdEncoding.EncodeToString([]byte("ctx:"+pat))); err != nil {
					return errors.New("preset enabled; could not store the credential")
				}
			}
		} else {
			fmt.Fprintf(out, "Store base64(email:pat) at the hidden prompt: ctx secret set %s ADO_AUTH\n", p.Name)
		}
	case "azure":
		fmt.Fprintf(out, "Store the service principal ID and secret with ctx secret set %s MCP_AZURE_CLIENT_ID and ctx secret set %s MCP_AZURE_CLIENT_SECRET.\n", p.Name, p.Name)
	case "aws":
		fmt.Fprintf(out, "Configure AWS profile %q in the server home %s.\n", target, filepath.Join(base, "homes", "aws"))
	}
	fmt.Fprintln(out, "Connect this project with ctx mcp connect claude or ctx mcp connect codex.")
	return nil
}

func disablePreset(base, client, name string, out io.Writer) error {
	if _, ok := presetCommands[name]; !ok {
		return errors.New("disable accepts catalog presets; manage custom servers in servers.toml")
	}
	path := filepath.Join(base, "enabled", name+".toml")
	if err := os.Remove(path); err != nil {
		return fmt.Errorf("cannot disable preset %s for %s: %w", name, client, err)
	}
	fmt.Fprintf(out, "Disabled %s for %s. Disconnect any running server in your MCP host.\n", name, client)
	return nil
}
