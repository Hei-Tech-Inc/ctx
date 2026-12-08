package main

import (
	"fmt"
	"io"
	"strings"

	"github.com/Hei-Tech-Inc/ctx/internal/knowledge"
	"github.com/Hei-Tech-Inc/ctx/internal/profile"
	"github.com/Hei-Tech-Inc/ctx/internal/secret"
)

func validKnowledgeProfile(name string) bool {
	return name != "" && name != "." && name != ".." && !strings.ContainsAny(name, "/\\")
}

func runMemory(args []string, out, stderr io.Writer) int {
	if len(args) < 2 || !validKnowledgeProfile(args[1]) {
		fmt.Fprint(stderr, knowledgeUsage)
		return 2
	}
	op, client := args[0], args[1]
	p, err := profile.Load(profile.Dir(), client)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	root := knowledge.Root(client)
	var result string
	switch {
	case op == "suggestions" && (len(args) == 2 || len(args) == 3):
		if len(args) == 3 {
			err = knowledge.SetMemorySuggestions(root, args[2])
		}
		mode := "off"
		if knowledge.SuggestsMemory(root) {
			mode = "on"
		}
		result = "Memory suggestions for " + client + ": " + mode
	case op == "recall" && (len(args) == 2 || len(args) == 3):
		query := ""
		if len(args) == 3 {
			query = args[2]
		}
		result, err = knowledge.Recall(root, client, query)
	case op == "forget" && len(args) == 3:
		err = knowledge.Forget(root, args[2])
		result = "Forgot " + args[2] + " for " + client
	case op == "remember" && len(args) == 4:
		var st *knowledge.Store
		st, err = knowledge.Load(root)
		if err == nil {
			r := secret.LoadRedactor(p, st, secret.ProviderGetter{})
			var note knowledge.Memory
			note, err = knowledge.NewMemory(r.String(args[2]), r.String(args[3]))
			if err == nil {
				err = note.Save(root)
				result = "Remembered for " + client + ": " + note.ID
			}
		}
	default:
		fmt.Fprint(stderr, knowledgeUsage)
		return 2
	}
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	if result != "" {
		fmt.Fprintln(out, result)
	}
	return 0
}
