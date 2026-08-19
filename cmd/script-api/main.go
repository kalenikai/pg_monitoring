// script-api is a small Linux HTTP service that runs allowlisted bash scripts
// and serves allowlisted *.go / *.gz files via a REST API.
package main

import (
	"bytes"
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

var fileNameRe = regexp.MustCompile(`^[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}$`)
var envKeyRe = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]{0,127}$`)

type config struct {
	listenAddr    string
	scriptDir     string
	goDir         string
	gzDir         string
	apiToken      string
	timeout       time.Duration
	maxConcurrent int
	maxOutput     int64
	maxGoBytes    int64
	maxGzBytes    int64
}

type server struct {
	cfg    config
	sem    chan struct{}
	logger *log.Logger
}

type runRequest struct {
	Args []string          `json:"args"`
	Env  map[string]string `json:"env"`
}

type runResponse struct {
	Script   string `json:"script"`
	ExitCode int    `json:"exit_code"`
	Stdout   string `json:"stdout"`
	Stderr   string `json:"stderr"`
	Duration string `json:"duration"`
	TimedOut bool   `json:"timed_out,omitempty"`
}

type scriptInfo struct {
	Name       string `json:"name"`
	Executable bool   `json:"executable"`
	Size       int64  `json:"size_bytes"`
}

type goFileInfo struct {
	Name string `json:"name"`
	Size int64  `json:"size_bytes"`
}

type goFileResponse struct {
	Name    string `json:"name"`
	Size    int64  `json:"size_bytes"`
	Content string `json:"content"`
}

type gzFileInfo struct {
	Name string `json:"name"`
	Size int64  `json:"size_bytes"`
}

type errorResponse struct {
	Error string `json:"error"`
}

func main() {
	cfg, err := loadConfig()
	if err != nil {
		log.Fatalf("config: %v", err)
	}

	s := &server{
		cfg:    cfg,
		sem:    make(chan struct{}, cfg.maxConcurrent),
		logger: log.New(os.Stdout, "", log.LstdFlags|log.Lmsgprefix),
	}

	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", s.handleHealth)
	mux.HandleFunc("GET /scripts", s.requireAuth(s.handleListScripts))
	mux.HandleFunc("POST /scripts/{name}/run", s.requireAuth(s.handleRunScript))
	mux.HandleFunc("GET /go", s.requireAuth(s.handleListGoFiles))
	mux.HandleFunc("GET /go/{name}", s.requireAuth(s.handleGetGoFile))
	mux.HandleFunc("GET /gz", s.requireAuth(s.handleListGzFiles))
	mux.HandleFunc("GET /gz/{name}", s.requireAuth(s.handleGetGzFile))

	writeTimeout := cfg.timeout + 10*time.Second
	if writeTimeout < 10*time.Minute {
		// Allow slow copies of large .gz archives over the wire.
		writeTimeout = 10 * time.Minute
	}

	srv := &http.Server{
		Addr:              cfg.listenAddr,
		Handler:           s.logRequests(mux),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      writeTimeout,
		IdleTimeout:       60 * time.Second,
	}

	s.logger.Printf("script-api listening on %s (script_dir=%s go_dir=%s gz_dir=%s timeout=%s)",
		cfg.listenAddr, cfg.scriptDir, cfg.goDir, cfg.gzDir, cfg.timeout)

	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatalf("listen: %v", err)
	}
}

func loadConfig() (config, error) {
	scriptDir, err := requireDir("SCRIPT_DIR", "./scripts")
	if err != nil {
		return config{}, err
	}
	goDir, err := requireDir("GO_DIR", "./cmd/script-api")
	if err != nil {
		return config{}, err
	}
	gzDir, err := requireDir("GZ_DIR", "./gz")
	if err != nil {
		return config{}, err
	}

	timeoutSec, err := strconv.Atoi(envOr("SCRIPT_TIMEOUT_SEC", "60"))
	if err != nil || timeoutSec < 1 {
		return config{}, fmt.Errorf("SCRIPT_TIMEOUT_SEC must be a positive integer")
	}

	maxConcurrent, err := strconv.Atoi(envOr("MAX_CONCURRENT", "4"))
	if err != nil || maxConcurrent < 1 {
		return config{}, fmt.Errorf("MAX_CONCURRENT must be a positive integer")
	}

	maxOutput, err := strconv.ParseInt(envOr("MAX_OUTPUT_BYTES", "1048576"), 10, 64)
	if err != nil || maxOutput < 1024 {
		return config{}, fmt.Errorf("MAX_OUTPUT_BYTES must be >= 1024")
	}

	maxGoBytes, err := strconv.ParseInt(envOr("MAX_GO_FILE_BYTES", "1048576"), 10, 64)
	if err != nil || maxGoBytes < 1024 {
		return config{}, fmt.Errorf("MAX_GO_FILE_BYTES must be >= 1024")
	}

	maxGzBytes, err := strconv.ParseInt(envOr("MAX_GZ_FILE_BYTES", "536870912"), 10, 64)
	if err != nil || maxGzBytes < 1024 {
		return config{}, fmt.Errorf("MAX_GZ_FILE_BYTES must be >= 1024")
	}

	token := os.Getenv("API_TOKEN")
	if token == "" {
		return config{}, errors.New("API_TOKEN is required")
	}

	listen := envOr("LISTEN_ADDR", "127.0.0.1:8080")
	if host, _, err := net.SplitHostPort(listen); err != nil {
		return config{}, fmt.Errorf("LISTEN_ADDR: %w", err)
	} else if host == "0.0.0.0" || host == "::" || host == "" {
		log.Printf("warning: binding to %s exposes the API on all interfaces; use a firewall and strong API_TOKEN", listen)
	}

	return config{
		listenAddr:    listen,
		scriptDir:     scriptDir,
		goDir:         goDir,
		gzDir:         gzDir,
		apiToken:      token,
		timeout:       time.Duration(timeoutSec) * time.Second,
		maxConcurrent: maxConcurrent,
		maxOutput:     maxOutput,
		maxGoBytes:    maxGoBytes,
		maxGzBytes:    maxGzBytes,
	}, nil
}

func requireDir(envKey, fallback string) (string, error) {
	abs, err := filepath.Abs(envOr(envKey, fallback))
	if err != nil {
		return "", fmt.Errorf("%s: %w", envKey, err)
	}
	info, err := os.Stat(abs)
	if err != nil {
		return "", fmt.Errorf("%s %q: %w", envKey, abs, err)
	}
	if !info.IsDir() {
		return "", fmt.Errorf("%s %q is not a directory", envKey, abs)
	}
	return abs, nil
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func (s *server) requireAuth(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		token := bearerToken(r)
		if token == "" || subtle.ConstantTimeCompare([]byte(token), []byte(s.cfg.apiToken)) != 1 {
			writeJSON(w, http.StatusUnauthorized, errorResponse{Error: "unauthorized"})
			return
		}
		next(w, r)
	}
}

func bearerToken(r *http.Request) string {
	h := r.Header.Get("Authorization")
	if strings.HasPrefix(strings.ToLower(h), "bearer ") {
		return strings.TrimSpace(h[7:])
	}
	return strings.TrimSpace(r.Header.Get("X-API-Token"))
}

func (s *server) logRequests(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rw := &statusWriter{ResponseWriter: w, status: http.StatusOK}
		next.ServeHTTP(rw, r)
		s.logger.Printf("%s %s %d %s", r.Method, r.URL.Path, rw.status, time.Since(start).Round(time.Millisecond))
	})
}

type statusWriter struct {
	http.ResponseWriter
	status int
	once   sync.Once
}

func (w *statusWriter) WriteHeader(code int) {
	w.once.Do(func() { w.status = code })
	w.ResponseWriter.WriteHeader(code)
}

func (s *server) handleHealth(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}

func (s *server) handleListScripts(w http.ResponseWriter, _ *http.Request) {
	entries, err := os.ReadDir(s.cfg.scriptDir)
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "failed to list scripts"})
		return
	}

	out := make([]scriptInfo, 0)
	for _, e := range entries {
		if e.IsDir() || !fileNameRe.MatchString(e.Name()) {
			continue
		}
		if !strings.HasSuffix(e.Name(), ".sh") {
			continue
		}
		info, err := e.Info()
		if err != nil {
			continue
		}
		mode := info.Mode()
		out = append(out, scriptInfo{
			Name:       e.Name(),
			Executable: mode&0111 != 0,
			Size:       info.Size(),
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	writeJSON(w, http.StatusOK, map[string]any{"scripts": out})
}

func (s *server) handleListGoFiles(w http.ResponseWriter, _ *http.Request) {
	entries, err := os.ReadDir(s.cfg.goDir)
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "failed to list go files"})
		return
	}

	out := make([]goFileInfo, 0)
	for _, e := range entries {
		if e.IsDir() || !fileNameRe.MatchString(e.Name()) || !strings.HasSuffix(e.Name(), ".go") {
			continue
		}
		info, err := e.Info()
		if err != nil {
			continue
		}
		out = append(out, goFileInfo{Name: e.Name(), Size: info.Size()})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	writeJSON(w, http.StatusOK, map[string]any{"files": out})
}

func (s *server) handleGetGoFile(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	path, err := resolveSafeFile(s.cfg.goDir, name, ".go")
	if err != nil {
		status := http.StatusBadRequest
		if strings.Contains(err.Error(), "not found") {
			status = http.StatusNotFound
		}
		writeJSON(w, status, errorResponse{Error: err.Error()})
		return
	}

	info, err := os.Stat(path)
	if err != nil {
		writeJSON(w, http.StatusNotFound, errorResponse{Error: fmt.Sprintf("go file %q not found", name)})
		return
	}
	if info.Size() > s.cfg.maxGoBytes {
		writeJSON(w, http.StatusRequestEntityTooLarge, errorResponse{
			Error: fmt.Sprintf("go file exceeds MAX_GO_FILE_BYTES (%d)", s.cfg.maxGoBytes),
		})
		return
	}

	f, err := os.Open(path)
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "failed to read go file"})
		return
	}
	defer f.Close()

	limited := io.LimitReader(f, s.cfg.maxGoBytes+1)
	data, err := io.ReadAll(limited)
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "failed to read go file"})
		return
	}
	if int64(len(data)) > s.cfg.maxGoBytes {
		writeJSON(w, http.StatusRequestEntityTooLarge, errorResponse{
			Error: fmt.Sprintf("go file exceeds MAX_GO_FILE_BYTES (%d)", s.cfg.maxGoBytes),
		})
		return
	}

	writeJSON(w, http.StatusOK, goFileResponse{
		Name:    name,
		Size:    int64(len(data)),
		Content: string(data),
	})
}

func (s *server) handleListGzFiles(w http.ResponseWriter, _ *http.Request) {
	entries, err := os.ReadDir(s.cfg.gzDir)
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "failed to list gz files"})
		return
	}

	out := make([]gzFileInfo, 0)
	for _, e := range entries {
		if e.IsDir() || !fileNameRe.MatchString(e.Name()) || !strings.HasSuffix(e.Name(), ".gz") {
			continue
		}
		info, err := e.Info()
		if err != nil {
			continue
		}
		out = append(out, gzFileInfo{Name: e.Name(), Size: info.Size()})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	writeJSON(w, http.StatusOK, map[string]any{"files": out})
}

// handleGetGzFile copies an allowlisted *.gz file from GZ_DIR to the HTTP response
// as a binary download (application/gzip).
func (s *server) handleGetGzFile(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	path, err := resolveSafeFile(s.cfg.gzDir, name, ".gz")
	if err != nil {
		status := http.StatusBadRequest
		if strings.Contains(err.Error(), "not found") {
			status = http.StatusNotFound
		}
		writeJSON(w, status, errorResponse{Error: err.Error()})
		return
	}

	info, err := os.Stat(path)
	if err != nil {
		writeJSON(w, http.StatusNotFound, errorResponse{Error: fmt.Sprintf("gz file %q not found", name)})
		return
	}
	if info.Size() > s.cfg.maxGzBytes {
		writeJSON(w, http.StatusRequestEntityTooLarge, errorResponse{
			Error: fmt.Sprintf("gz file exceeds MAX_GZ_FILE_BYTES (%d)", s.cfg.maxGzBytes),
		})
		return
	}

	f, err := os.Open(path)
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "failed to read gz file"})
		return
	}
	defer f.Close()

	w.Header().Set("Content-Type", "application/gzip")
	w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, name))
	w.Header().Set("Content-Length", strconv.FormatInt(info.Size(), 10))
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(http.StatusOK)

	limited := io.LimitReader(f, s.cfg.maxGzBytes)
	if _, err := io.Copy(w, limited); err != nil {
		s.logger.Printf("gz copy %s: %v", name, err)
	}
}

func (s *server) handleRunScript(w http.ResponseWriter, r *http.Request) {
	name := r.PathValue("name")
	scriptPath, err := s.resolveScript(name)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, errorResponse{Error: err.Error()})
		return
	}

	var req runRequest
	if r.Body != nil && r.ContentLength != 0 {
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20))
		dec.DisallowUnknownFields()
		if err := dec.Decode(&req); err != nil {
			writeJSON(w, http.StatusBadRequest, errorResponse{Error: "invalid JSON body"})
			return
		}
	}
	if err := validateRunRequest(req); err != nil {
		writeJSON(w, http.StatusBadRequest, errorResponse{Error: err.Error()})
		return
	}

	select {
	case s.sem <- struct{}{}:
		defer func() { <-s.sem }()
	default:
		writeJSON(w, http.StatusTooManyRequests, errorResponse{Error: "too many concurrent runs"})
		return
	}

	result, err := s.runScript(r.Context(), scriptPath, name, req)
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, errorResponse{Error: err.Error()})
		return
	}

	status := http.StatusOK
	if result.TimedOut {
		status = http.StatusGatewayTimeout
	} else if result.ExitCode != 0 {
		status = http.StatusConflict
	}
	writeJSON(w, status, result)
}

func (s *server) resolveScript(name string) (string, error) {
	resolved, err := resolveSafeFile(s.cfg.scriptDir, name, ".sh")
	if err != nil {
		return "", err
	}
	info, err := os.Stat(resolved)
	if err != nil || info.IsDir() {
		return "", fmt.Errorf("script %q not found", name)
	}
	if info.Mode()&0111 == 0 {
		return "", fmt.Errorf("script %q is not executable", name)
	}
	return resolved, nil
}

// resolveSafeFile returns an absolute path for name under dir if it is a regular
// file living directly in dir (no traversal, no subdirs) with the given suffix.
func resolveSafeFile(dir, name, suffix string) (string, error) {
	kind := "file"
	switch suffix {
	case ".sh":
		kind = "script"
	case ".go":
		kind = "go file"
	case ".gz":
		kind = "gz file"
	}

	if !fileNameRe.MatchString(name) || !strings.HasSuffix(name, suffix) {
		return "", fmt.Errorf("invalid %s name; use a %s file with [A-Za-z0-9._-] only", kind, suffix)
	}
	if strings.Contains(name, "/") || strings.Contains(name, `\`) {
		return "", fmt.Errorf("invalid %s name", kind)
	}

	full := filepath.Join(dir, name)
	resolved, err := filepath.EvalSymlinks(full)
	if err != nil {
		if os.IsNotExist(err) {
			return "", fmt.Errorf("%s %q not found", kind, name)
		}
		return "", fmt.Errorf("%s not accessible", kind)
	}
	dirResolved, err := filepath.EvalSymlinks(dir)
	if err != nil {
		return "", errors.New("directory not accessible")
	}
	if resolved != filepath.Join(dirResolved, filepath.Base(resolved)) {
		return "", fmt.Errorf("%s must live directly under the configured directory", kind)
	}

	info, err := os.Stat(resolved)
	if err != nil || info.IsDir() {
		return "", fmt.Errorf("%s %q not found", kind, name)
	}
	return resolved, nil
}

func validateRunRequest(req runRequest) error {
	if len(req.Args) > 32 {
		return errors.New("at most 32 args allowed")
	}
	for _, a := range req.Args {
		if len(a) > 4096 {
			return errors.New("arg too long")
		}
		if strings.ContainsRune(a, 0) {
			return errors.New("args must be valid text")
		}
	}
	if len(req.Env) > 32 {
		return errors.New("at most 32 env vars allowed")
	}
	for k, v := range req.Env {
		if !envKeyRe.MatchString(k) {
			return fmt.Errorf("invalid env key %q", k)
		}
		if strings.HasPrefix(k, "BASH") || k == "PATH" || k == "LD_PRELOAD" || k == "LD_LIBRARY_PATH" || k == "IFS" || k == "HOME" || k == "SHELL" {
			return fmt.Errorf("env key %q is not allowed", k)
		}
		if len(v) > 4096 || strings.ContainsRune(v, 0) {
			return fmt.Errorf("invalid env value for %q", k)
		}
	}
	return nil
}

func (s *server) runScript(parent context.Context, scriptPath, name string, req runRequest) (*runResponse, error) {
	ctx, cancel := context.WithTimeout(parent, s.cfg.timeout)
	defer cancel()

	cmd := exec.CommandContext(ctx, "/bin/bash", append([]string{scriptPath}, req.Args...)...)
	cmd.Dir = s.cfg.scriptDir
	cmd.Env = append(os.Environ(), "SCRIPT_API=1")
	for k, v := range req.Env {
		cmd.Env = append(cmd.Env, k+"="+v)
	}

	var stdout, stderr limitedBuffer
	stdout.limit = s.cfg.maxOutput
	stderr.limit = s.cfg.maxOutput
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr

	start := time.Now()
	err := cmd.Run()
	dur := time.Since(start)

	resp := &runResponse{
		Script:   name,
		Stdout:   stdout.String(),
		Stderr:   stderr.String(),
		Duration: dur.Round(time.Millisecond).String(),
	}

	if ctx.Err() == context.DeadlineExceeded {
		resp.TimedOut = true
		resp.ExitCode = -1
		return resp, nil
	}
	if err == nil {
		resp.ExitCode = 0
		return resp, nil
	}
	var ee *exec.ExitError
	if errors.As(err, &ee) {
		resp.ExitCode = ee.ExitCode()
		return resp, nil
	}
	return nil, fmt.Errorf("failed to start script: %w", err)
}

type limitedBuffer struct {
	buf   bytes.Buffer
	limit int64
	trunc bool
}

func (b *limitedBuffer) Write(p []byte) (int, error) {
	remain := b.limit - int64(b.buf.Len())
	if remain <= 0 {
		b.trunc = true
		return len(p), nil
	}
	if int64(len(p)) > remain {
		_, _ = b.buf.Write(p[:remain])
		b.trunc = true
		return len(p), nil
	}
	return b.buf.Write(p)
}

func (b *limitedBuffer) String() string {
	s := b.buf.String()
	if b.trunc {
		return s + "\n...[output truncated]..."
	}
	return s
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	enc := json.NewEncoder(w)
	enc.SetEscapeHTML(true)
	_ = enc.Encode(v)
}
