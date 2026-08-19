package main

import (
	"bytes"
	"encoding/json"
	"io"
	"log"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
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

func TestGetGoFile(t *testing.T) {
	dir := t.TempDir()
	content := "package demo\n\nfunc Hello() string { return \"hi\" }\n"
	if err := os.WriteFile(filepath.Join(dir, "demo.go"), []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "ignore.txt"), []byte("nope"), 0o644); err != nil {
		t.Fatal(err)
	}

	s := &server{
		cfg: config{
			goDir:      dir,
			apiToken:   "secret-token",
			maxGoBytes: 1 << 20,
		},
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /go", s.requireAuth(s.handleListGoFiles))
	mux.HandleFunc("GET /go/{name}", s.requireAuth(s.handleGetGoFile))

	t.Run("list", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/go", nil)
		req.Header.Set("Authorization", "Bearer secret-token")
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusOK {
			t.Fatalf("got %d body=%s", rr.Code, rr.Body.String())
		}
		if !strings.Contains(rr.Body.String(), `"demo.go"`) {
			t.Fatalf("expected demo.go in list: %s", rr.Body.String())
		}
		if strings.Contains(rr.Body.String(), "ignore.txt") {
			t.Fatalf("txt files should not be listed: %s", rr.Body.String())
		}
	})

	t.Run("get", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/go/demo.go", nil)
		req.Header.Set("Authorization", "Bearer secret-token")
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusOK {
			t.Fatalf("got %d body=%s", rr.Code, rr.Body.String())
		}
		var resp goFileResponse
		if err := json.Unmarshal(rr.Body.Bytes(), &resp); err != nil {
			t.Fatal(err)
		}
		if resp.Name != "demo.go" || resp.Content != content {
			t.Fatalf("unexpected response: %+v", resp)
		}
	})

	t.Run("traversal", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/go/../demo.go", nil)
		req.Header.Set("Authorization", "Bearer secret-token")
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code == http.StatusOK {
			t.Fatalf("expected rejection, got %d", rr.Code)
		}
	})

	t.Run("missing", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/go/missing.go", nil)
		req.Header.Set("Authorization", "Bearer secret-token")
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusNotFound {
			t.Fatalf("got %d", rr.Code)
		}
	})

	t.Run("unauthorized", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/go/demo.go", nil)
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusUnauthorized {
			t.Fatalf("got %d", rr.Code)
		}
	})
}

func TestGetGzFile(t *testing.T) {
	dir := t.TempDir()
	payload := []byte{0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xff, 0x01, 0x00, 0x00, 0xff, 0xff, 0x00, 0x00, 0x00, 0x00}
	if err := os.WriteFile(filepath.Join(dir, "bundle.tar.gz"), payload, 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "ignore.txt"), []byte("nope"), 0o644); err != nil {
		t.Fatal(err)
	}

	s := &server{
		cfg: config{
			gzDir:      dir,
			apiToken:   "secret-token",
			maxGzBytes: 1 << 20,
		},
		logger: log.New(io.Discard, "", 0),
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /gz", s.requireAuth(s.handleListGzFiles))
	mux.HandleFunc("GET /gz/{name}", s.requireAuth(s.handleGetGzFile))

	t.Run("list", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/gz", nil)
		req.Header.Set("Authorization", "Bearer secret-token")
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusOK {
			t.Fatalf("got %d body=%s", rr.Code, rr.Body.String())
		}
		if !strings.Contains(rr.Body.String(), `"bundle.tar.gz"`) {
			t.Fatalf("expected bundle.tar.gz in list: %s", rr.Body.String())
		}
		if strings.Contains(rr.Body.String(), "ignore.txt") {
			t.Fatalf("txt files should not be listed: %s", rr.Body.String())
		}
	})

	t.Run("get copies bytes", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/gz/bundle.tar.gz", nil)
		req.Header.Set("Authorization", "Bearer secret-token")
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusOK {
			t.Fatalf("got %d body=%s", rr.Code, rr.Body.String())
		}
		if ct := rr.Header().Get("Content-Type"); ct != "application/gzip" {
			t.Fatalf("content-type=%q", ct)
		}
		if cd := rr.Header().Get("Content-Disposition"); !strings.Contains(cd, "bundle.tar.gz") {
			t.Fatalf("content-disposition=%q", cd)
		}
		if !bytes.Equal(rr.Body.Bytes(), payload) {
			t.Fatalf("copied bytes mismatch: got %v want %v", rr.Body.Bytes(), payload)
		}
	})

	t.Run("too large", func(t *testing.T) {
		s.cfg.maxGzBytes = 4
		req := httptest.NewRequest(http.MethodGet, "/gz/bundle.tar.gz", nil)
		req.Header.Set("Authorization", "Bearer secret-token")
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusRequestEntityTooLarge {
			t.Fatalf("got %d", rr.Code)
		}
		s.cfg.maxGzBytes = 1 << 20
	})

	t.Run("traversal", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/gz/../bundle.tar.gz", nil)
		req.Header.Set("Authorization", "Bearer secret-token")
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code == http.StatusOK {
			t.Fatalf("expected rejection, got %d", rr.Code)
		}
	})

	t.Run("missing", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/gz/missing.gz", nil)
		req.Header.Set("Authorization", "Bearer secret-token")
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusNotFound {
			t.Fatalf("got %d", rr.Code)
		}
	})

	t.Run("unauthorized", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/gz/bundle.tar.gz", nil)
		rr := httptest.NewRecorder()
		mux.ServeHTTP(rr, req)
		if rr.Code != http.StatusUnauthorized {
			t.Fatalf("got %d", rr.Code)
		}
	})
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
