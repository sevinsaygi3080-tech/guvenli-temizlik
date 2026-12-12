package main

import (
	"context"
	"strings"
	"testing"
)

// While a script run is in progress (runMu held), a second run must fail
// early with a clear message instead of spawning a process that the
// script's flock would reject.
func TestRunScriptBusyGuard(t *testing.T) {
	a := &App{}
	a.runMu.Lock()
	defer a.runMu.Unlock()
	_, err := a.runScriptContext(context.Background(), "--dogrula")
	if err == nil || !strings.Contains(err.Error(), "sürüyor") {
		t.Fatalf("meşgul koruması yanlış: %v", err)
	}
}
