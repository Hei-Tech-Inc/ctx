package mcpserver

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/Hei-Tech-Inc/ctx/internal/knowledge"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

func TestMemorySuggestionsReviewRecallAndForget(t *testing.T) {
	f := newFixture(t, "")
	f.acme()
	root := filepath.Join(f.ctxDir, "knowledge", "acme")
	var reviews atomic.Int32
	cs := connectClient(t, f.deps(), Options{Profile: "acme"}, nil, &mcp.ClientOptions{ElicitationHandler: func(_ context.Context, req *mcp.ElicitRequest) (*mcp.ElicitResult, error) {
		switch reviews.Add(1) {
		case 1:
			return &mcp.ElicitResult{Action: "decline"}, nil
		case 2:
			if !strings.Contains(req.Params.Message, "draft lesson") || !strings.Contains(req.Params.Message, "acme") {
				t.Errorf("review missing context: %s", req.Params.Message)
			}
			return &mcp.ElicitResult{Action: "accept", Content: map[string]any{"lesson": "Reviewed gateway lesson"}}, nil
		default:
			return &mcp.ElicitResult{Action: "accept", Content: map[string]any{"confirm": true}}, nil
		}
	}})
	input := map[string]any{"source": "on-call handoff", "lesson": "draft lesson", "suggested": true}
	if _, bad := call(t, cs, "remember", input); !bad || reviews.Load() != 0 {
		t.Fatal("unexpected unsolicited proposal")
	}
	input["suggested"] = false
	if text, _ := call(t, cs, "remember", input); text != notRunDeclined {
		t.Fatal(text)
	}
	if err := knowledge.SetMemorySuggestions(root, "on"); err != nil {
		t.Fatal(err)
	}
	if text, _ := call(t, cs, "client_context", nil); !strings.Contains(text, "suggestions: on") {
		t.Fatal(text)
	}
	input["suggested"] = true
	text, bad := call(t, cs, "remember", input)
	if bad {
		t.Fatal(text)
	}
	id := strings.TrimPrefix(text, "Remembered for acme: ")
	// A new session sees the approved edit, not the discarded draft.
	other := connect(t, f.deps(), Options{Profile: "acme"}, nil)
	text, bad = call(t, other, "recall", map[string]any{"query": "GATEWAY"})
	if bad || !strings.Contains(text, "on-call handoff") || !strings.Contains(text, "Reviewed gateway lesson") || strings.Contains(text, "draft lesson") {
		t.Fatal(text)
	}
	if text, bad := call(t, cs, "forget", map[string]any{"id": id}); bad {
		t.Fatal(text)
	}
	if text, _ := call(t, other, "recall", nil); !strings.Contains(text, "No matching") {
		t.Fatal(text)
	}
	b, err := os.ReadFile(filepath.Join(root, "activity.jsonl"))
	if err != nil {
		t.Fatal(err)
	}
	for _, s := range []string{"draft lesson", "on-call handoff", "Reviewed gateway lesson", "GATEWAY"} {
		if strings.Contains(string(b), s) {
			t.Fatalf("memory input persisted in activity log: %s", s)
		}
	}
}
