package knowledge

import (
	"crypto/sha256"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
	"unicode"
)

// Memory is an inert, user-approved note. The ID identifies its source and
// exact text. Changing either creates a separate note.
type Memory struct{ ID, Source, Text string }

func NewMemory(source, text string) (Memory, error) {
	source, text = strings.TrimSpace(source), strings.TrimSpace(text)
	if source == "" || text == "" || len(source) > 200 || len(text) > 2000 || strings.IndexFunc(source+text, unicode.IsControl) >= 0 {
		return Memory{}, errors.New("provide a single-line source (1–200 bytes) and lesson (1–2000 bytes)")
	}
	sum := sha256.Sum256([]byte(source + "\n" + text))
	return Memory{fmt.Sprintf("%x", sum[:12]), source, text}, nil
}

func (m Memory) Save(root string) error {
	dir := filepath.Join(root, "memories")
	if err := os.MkdirAll(dir, 0700); err != nil {
		return err
	}
	// Publish a complete immutable file; a concurrent retry keeps the original date.
	f, err := os.CreateTemp(dir, ".pending-")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	_, err = fmt.Fprintf(f, "Saved: %s\nSource: %s\n\n%s\n", time.Now().UTC().Format(time.DateOnly), m.Source, m.Text)
	closeErr := f.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	err = os.Link(f.Name(), filepath.Join(dir, m.ID+".md"))
	if errors.Is(err, os.ErrExist) {
		return nil
	}
	return err
}

func memoryPath(root, id string) (string, error) {
	if len(id) != 24 || strings.Trim(id, "0123456789abcdef") != "" {
		return "", errors.New("invalid memory ID; use recall to list IDs")
	}
	return filepath.Join(root, "memories", id+".md"), nil
}

func ReadMemory(root, id string) (string, error) {
	p, err := memoryPath(root, id)
	if err != nil {
		return "", err
	}
	st, err := os.Lstat(p)
	if err != nil {
		return "", err
	}
	if !st.Mode().IsRegular() {
		return "", errors.New("expected a regular memory file")
	}
	b, err := os.ReadFile(p)
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%s | %s", id, strings.TrimSpace(string(b))), nil
}

func Recall(root, client, query string) (string, error) {
	files, err := os.ReadDir(filepath.Join(root, "memories"))
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return "", err
	}
	var hits []string
	for _, f := range files {
		if !f.Type().IsRegular() || !strings.HasSuffix(f.Name(), ".md") {
			continue
		}
		note, err := ReadMemory(root, strings.TrimSuffix(f.Name(), ".md"))
		if err != nil {
			if errors.Is(err, os.ErrNotExist) {
				continue
			}
			return "", err
		}
		if strings.Contains(strings.ToLower(note), strings.ToLower(query)) {
			hits = append(hits, note)
		}
	}
	if len(hits) == 0 {
		return "No matching memories for " + client, nil
	}
	return "Client: " + client + "\n" + strings.Join(hits, "\n\n"), nil
}

func Forget(root, id string) error {
	p, err := memoryPath(root, id)
	if err != nil {
		return err
	}
	return os.Remove(p)
}

func SuggestsMemory(root string) bool {
	b, err := os.ReadFile(filepath.Join(root, "memory-suggestions"))
	return err == nil && string(b) == "on\n"
}
func SetMemorySuggestions(root, mode string) error {
	if mode != "on" && mode != "off" {
		return errors.New("memory suggestions must be on or off")
	}
	return writeAtomic(filepath.Join(root, "memory-suggestions"), []byte(mode+"\n"))
}
