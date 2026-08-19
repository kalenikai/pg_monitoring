package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestResolveScriptRejectsTraversal(t *testing.T) {
	dir := t.TempDir()
	s := &server{cfg: config{scriptDir: dir}}

	if _, err := s.resolveScript("../etc/passwd"); err == nil {
		t.Fatal("expected traversal rejection")
	}
	if _, err := s.resolveScript("evil.sh/../../x"); err == nil {
		t.Fatal("expected bad name rejection")
	}
}

func TestRunScriptHappyPath(t *testing.T) {
	dir := t.TempDir()
	script := filepath.Join(dir, "hello.sh")
	if err := os.WriteFile(script, []byte("#!/bin/bash\necho \"hi-$1\"\n"), 0o755); err != nil {
		t.Fatal(err)
	}

	s := &server{
		cfg: config{
			scriptDir:     dir,
			apiToken:      "secret-token",
			timeout:       5 * time.Second,
			maxConcurrent: 2,
			maxOutput:     1 << 20,
		},
		sem: make(chan struct{}, 2),
	}

	mux := http.NewServeMux()
	mux.HandleFunc("POST /scripts/{name}/run", s.requireAuth(s.handleRunScript))
	mux.HandleFunc("GET /scripts", s.requireAuth(s.handleListScripts))
	mux.HandleFunc("GET /health", s.handleHealth)

	t.Run("unauthorized", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodPost, "/scripts/hello.sh/run", bytes.NewBufferString(`{"args":["a"]}`))
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusUnauthorized {
			t.Fatalf("got %d", rr.Code)
		}
	})

	t.Run("run", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodPost, "/scripts/hello.sh/run", bytes.NewBufferString(`{"args":["world"]}`))
		req.Header.Set("Authorization", "Bearer secret-token")
		req.Header.Set("Content-Type", "application/json")
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusOK {
			t.Fatalf("got %d body=%s", rr.Code, rr.Body.String())
		}
		var resp runResponse
		if err := json.Unmarshal(rr.Body.Bytes(), &resp); err != nil {
			t.Fatal(err)
		}
		if resp.ExitCode != 0 || resp.Stdout != "hi-world\n" {
			t.Fatalf("unexpected response: %+v", resp)
		}
	})

	t.Run("list", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/scripts", nil)
		req.Header.Set("X-API-Token", "secret-token")
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusOK {
			t.Fatalf("got %d", rr.Code)
		}
	})

	t.Run("health", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/health", nil)
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusOK {
			t.Fatalf("got %d", rr.Code)
		}
	})
}

func TestValidateRunRequestBlocksDangerousEnv(t *testing.T) {
	err := validateRunRequest(runRequest{Env: map[string]string{"LD_PRELOAD": "x"}})
	if err == nil {
		t.Fatal("expected LD_PRELOAD rejection")
	}
}
