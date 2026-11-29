// Package main serves the PipeVid Benchmark Dashboard.
// It exposes a minimal HTTP server that:
//   - Serves the single-page dashboard at GET /
//   - Triggers benchmark runs via POST /api/run (streams progress over SSE)
//   - Broadcasts SSE events to all connected clients via GET /api/stream
//
// Benchmark logic uses real HTTP calls to the PipeVid backend; no k6 required.
// Run from any directory:
//
//	go run ./bench/cmd/benchdash   (from project root)
//	BACKEND_URL=http://localhost:8080 go run .
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"math"
	"mime/multipart"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// ---------------------------------------------------------------------------
// SSE types
// ---------------------------------------------------------------------------

type BenchmarkRequest struct {
	Test        string `json:"test"`        // "transcode" | "views"
	Concurrency int    `json:"concurrency"` // job count or rps
	Mode        string `json:"mode"`        // "async" | "sync"
}

type SSEEvent struct {
	Type   string      `json:"type"`
	RunID  string      `json:"runId"`
	Msg    string      `json:"msg,omitempty"`
	Pct    int         `json:"pct,omitempty"`
	Metric string      `json:"metric,omitempty"`
	Value  interface{} `json:"value,omitempty"`
	Unit   string      `json:"unit,omitempty"`
	Pass   *bool       `json:"pass,omitempty"`
}

// ---------------------------------------------------------------------------
// SSE broker
// ---------------------------------------------------------------------------

var (
	clients      = make(map[chan SSEEvent]bool)
	clientsMu    sync.Mutex
	resultsStore []map[string]interface{}
	resultsMu    sync.RWMutex
)

func addClient(ch chan SSEEvent) {
	clientsMu.Lock()
	clients[ch] = true
	clientsMu.Unlock()
}

func removeClient(ch chan SSEEvent) {
	clientsMu.Lock()
	delete(clients, ch)
	clientsMu.Unlock()
	// drain so goroutines sending don't block
	for len(ch) > 0 {
		<-ch
	}
	close(ch)
}

func broadcast(ev SSEEvent) {
	clientsMu.Lock()
	defer clientsMu.Unlock()
	for ch := range clients {
		select {
		case ch <- ev:
		default: // slow client — drop
		}
	}
}

// ---------------------------------------------------------------------------
// Helpers — PipeVid API
// ---------------------------------------------------------------------------

func backendURL() string {
	if u := os.Getenv("BACKEND_URL"); u != "" {
		return u
	}
	return "http://localhost:8080"
}

func jsonPost(ctx context.Context, url, token string, body interface{}) ([]byte, int, error) {
	b, _ := json.Marshal(body)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(b))
	if err != nil {
		return nil, 0, err
	}
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return nil, 0, err
	}
	defer resp.Body.Close()
	rb, _ := io.ReadAll(resp.Body)
	return rb, resp.StatusCode, nil
}

// registerAndLogin creates a throwaway account and returns a JWT token.
func registerAndLogin(ctx context.Context, tag string) (string, error) {
	base := backendURL()
	ts := time.Now().UnixNano()
	email := fmt.Sprintf("bench_%s_%d@bench.internal", tag, ts)
	name := fmt.Sprintf("bench_%s_%d", tag, ts)

	rb, code, err := jsonPost(ctx, base+"/v1/auth/register", "", map[string]string{
		"username": name, "email": email, "password": "benchpass123!",
	})
	if err != nil {
		return "", fmt.Errorf("register network err: %w", err)
	}
	var regResp struct{ Token string `json:"token"` }
	json.Unmarshal(rb, &regResp)
	if regResp.Token != "" {
		return regResp.Token, nil
	}

	rb, code, err = jsonPost(ctx, base+"/v1/auth/login", "", map[string]string{
		"email": email, "password": "benchpass123!",
	})
	if err != nil {
		return "", fmt.Errorf("login network err: %w", err)
	}
	var loginResp struct{ Token string `json:"token"` }
	if err := json.Unmarshal(rb, &loginResp); err != nil || loginResp.Token == "" {
		return "", fmt.Errorf("login parse (status %d): body=%s", code, rb)
	}
	return loginResp.Token, nil
}

// getUploadURL calls POST /v1/studio/upload-url and returns videoID + presigned URL.
func getUploadURL(ctx context.Context, token, title string) (string, string, error) {
	base := backendURL()
	rb, code, err := jsonPost(ctx, base+"/v1/studio/upload-url", token, map[string]string{
		"title": title, "file_name": "bench.mp4", "visibility": "public",
	})
	if err != nil {
		return "", "", err
	}
	if code < 200 || code >= 300 {
		return "", "", fmt.Errorf("upload-url %d: %s", code, rb)
	}
	var r struct {
		VideoID   string `json:"video_id"`
		UploadURL string `json:"upload_url"`
	}
	json.Unmarshal(rb, &r)
	return r.VideoID, rewriteMinioURL(r.UploadURL), nil
}

// minioExternal returns the MinIO URL reachable from the host.
// The backend generates presigned URLs with the internal Docker hostname
// (e.g. http://minio:9000/…); rewrite it to the externally-exposed address.
func minioExternal() string {
	if u := os.Getenv("MINIO_EXTERNAL_URL"); u != "" {
		return strings.TrimRight(u, "/")
	}
	return "http://localhost:9000"
}

// rewriteMinioURL replaces the internal MinIO host/port in a presigned URL
// with the externally-accessible address so the benchdash (running on the
// host) can PUT files directly without going through the Docker network.
func rewriteMinioURL(rawURL string) string {
	// Parse the presigned URL and swap out the host.
	u, err := url.Parse(rawURL)
	if err != nil {
		return rawURL
	}
	ext, err := url.Parse(minioExternal())
	if err != nil {
		return rawURL
	}
	u.Scheme = ext.Scheme
	u.Host = ext.Host
	return u.String()
}

func uploadFile(ctx context.Context, url string) error {
	videoPath := os.Getenv("BENCH_VIDEO")
	if videoPath == "" {
		defaultPath := "/home/anhnq/Downloads/PipeVid/bench/sample.mp4"
		if _, err := os.Stat(defaultPath); err == nil {
			videoPath = defaultPath
		}
	}
	var data []byte
	if videoPath != "" {
		b, err := os.ReadFile(videoPath)
		if err != nil {
			return err
		}
		data = b
	} else {
		// 32-byte MP4 ftyp stub fallback
		data = []byte{
			0x00, 0x00, 0x00, 0x20, 0x66, 0x74, 0x79, 0x70,
			0x69, 0x73, 0x6F, 0x6D, 0x00, 0x00, 0x02, 0x00,
			0x69, 0x73, 0x6F, 0x6D, 0x69, 0x73, 0x6F, 0x32,
			0x61, 0x76, 0x63, 0x31, 0x6D, 0x70, 0x34, 0x31,
		}
	}

	req, _ := http.NewRequestWithContext(ctx, http.MethodPut, url, bytes.NewReader(data))
	req.ContentLength = int64(len(data))
	req.Header.Set("Content-Type", "video/mp4")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		b, _ := io.ReadAll(resp.Body)
		return fmt.Errorf("MinIO upload status %d: %s", resp.StatusCode, b)
	}
	return nil
}

// confirmUpload calls POST /v1/studio/confirm-upload.
func confirmUpload(ctx context.Context, token, videoID string) error {
	base := backendURL()
	rb, code, err := jsonPost(ctx, base+"/v1/studio/confirm-upload", token, map[string]string{
		"video_id": videoID,
	})
	if err != nil {
		return err
	}
	if code < 200 || code >= 300 {
		return fmt.Errorf("confirm-upload %d: %s", code, rb)
	}
	return nil
}

// waitComplete polls until status = complete|failed or timeout.
func waitComplete(ctx context.Context, token, videoID string, timeout time.Duration) (string, time.Duration, error) {
	deadline := time.Now().Add(timeout)
	start := time.Now()
	for time.Now().Before(deadline) {
		rb, _, err := get(ctx, backendURL()+"/v1/videos/"+videoID, token)
		if err != nil {
			return "", 0, err
		}
		var v struct{ Status string `json:"status"` }
		json.Unmarshal(rb, &v)
		if v.Status == "complete" || v.Status == "failed" {
			return v.Status, time.Since(start), nil
		}
		select {
		case <-ctx.Done():
			return "", 0, ctx.Err()
		case <-time.After(2 * time.Second):
		}
	}
	return "timeout", time.Since(start), nil
}

func get(ctx context.Context, url, token string) ([]byte, int, error) {
	req, _ := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return nil, 0, err
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	return b, resp.StatusCode, nil
}

// ---------------------------------------------------------------------------
// Benchmark logic
// ---------------------------------------------------------------------------

// percentile computes the p-th percentile (0–100) of a sorted slice.
func percentile(sorted []float64, p float64) float64 {
	if len(sorted) == 0 {
		return 0
	}
	idx := p / 100 * float64(len(sorted)-1)
	lo := int(math.Floor(idx))
	hi := int(math.Ceil(idx))
	if lo == hi {
		return sorted[lo]
	}
	return sorted[lo]*(float64(hi)-idx) + sorted[hi]*(idx-float64(lo))
}

func boolPtr(b bool) *bool { return &b }

// runTranscodeTest launches `concurrency` upload→transcode jobs in parallel.
func runTranscodeTest(ctx context.Context, runID string, concurrency int, mode string) {
	broadcast(SSEEvent{Type: "progress", RunID: runID,
		Msg: fmt.Sprintf("Đăng nhập & chuẩn bị %d job (%s mode)...", concurrency, mode), Pct: 5})

	token, err := registerAndLogin(ctx, fmt.Sprintf("tc%d", concurrency))
	if err != nil {
		broadcast(SSEEvent{Type: "progress", RunID: runID,
			Msg: "❌ Lỗi đăng nhập: " + err.Error(), Pct: 100})
		broadcast(SSEEvent{Type: "done", RunID: runID, Pass: boolPtr(false)})
		return
	}

	type result struct {
		status  string
		elapsed time.Duration
	}

	results := make([]result, concurrency)
	var wg sync.WaitGroup
	var doneCount int64
	startAll := time.Now()

	broadcast(SSEEvent{Type: "progress", RunID: runID,
		Msg: fmt.Sprintf("🚀 Khởi động %d job đồng thời...", concurrency), Pct: 15})

	for i := 0; i < concurrency; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			jobCtx, cancel := context.WithTimeout(ctx, 10*time.Minute)
			defer cancel()

			title := fmt.Sprintf("bench-%s-%d-%d", runID, concurrency, idx)
			videoID, uploadURL, err := getUploadURL(jobCtx, token, title)
			if err != nil {
				results[idx] = result{status: "error", elapsed: 0}
				broadcast(SSEEvent{Type: "progress", RunID: runID,
					Msg: fmt.Sprintf("❌ Job %d upload-url error: %v", idx+1, err), Pct: 100})
				return
			}
			if err := uploadFile(jobCtx, uploadURL); err != nil {
				results[idx] = result{status: "error", elapsed: 0}
				broadcast(SSEEvent{Type: "progress", RunID: runID,
					Msg: fmt.Sprintf("❌ Job %d upload-file error: %v", idx+1, err), Pct: 100})
				return
			}
			jobStart := time.Now()
			if err := confirmUpload(jobCtx, token, videoID); err != nil {
				results[idx] = result{status: "error", elapsed: 0}
				broadcast(SSEEvent{Type: "progress", RunID: runID,
					Msg: fmt.Sprintf("❌ Job %d confirm-upload error: %v", idx+1, err), Pct: 100})
				return
			}
			st, elapsed, err := waitComplete(jobCtx, token, videoID, 8*time.Minute)
			if err != nil {
				st = "error"
				broadcast(SSEEvent{Type: "progress", RunID: runID,
					Msg: fmt.Sprintf("❌ Job %d waitComplete error: %v", idx+1, err), Pct: 100})
			}
			results[idx] = result{status: st, elapsed: elapsed}
			_ = jobStart

			n := atomic.AddInt64(&doneCount, 1)
			pct := 15 + int(float64(n)/float64(concurrency)*70)
			broadcast(SSEEvent{Type: "progress", RunID: runID,
				Msg: fmt.Sprintf("✅ Job %d/%d hoàn thành (%s, %.1fs)",
					n, concurrency, st, elapsed.Seconds()), Pct: pct})
		}(i)
	}

	wg.Wait()
	totalElapsed := time.Since(startAll)

	// Compute metrics
	var t2s []float64
	success := 0
	for _, r := range results {
		if r.status == "complete" {
			success++
			t2s = append(t2s, r.elapsed.Seconds())
		}
	}
	sort.Float64s(t2s)

	throughput := float64(success) / totalElapsed.Minutes()
	t2p50 := percentile(t2s, 50)
	t2p95 := percentile(t2s, 95)

	broadcast(SSEEvent{Type: "progress", RunID: runID, Msg: "📊 Đang tính toán số đo...", Pct: 90})
	broadcast(SSEEvent{Type: "metric", RunID: runID, Metric: "throughput",
		Value: math.Round(throughput*10) / 10, Unit: "job/min"})
	broadcast(SSEEvent{Type: "metric", RunID: runID, Metric: "t2_p50",
		Value: math.Round(t2p50*10) / 10, Unit: "s"})
	broadcast(SSEEvent{Type: "metric", RunID: runID, Metric: "t2_p95",
		Value: math.Round(t2p95*10) / 10, Unit: "s"})
	broadcast(SSEEvent{Type: "metric", RunID: runID, Metric: "success_rate",
		Value: success, Unit: fmt.Sprintf("/%d jobs", concurrency)})

	pass := t2p95 <= 120 && success == concurrency
	broadcast(SSEEvent{Type: "progress", RunID: runID, Msg: "✅ Hoàn thành!", Pct: 100})
	broadcast(SSEEvent{Type: "done", RunID: runID, Pass: boolPtr(pass)})

	// Store result for comparison table
	resultsMu.Lock()
	resultsStore = append(resultsStore, map[string]interface{}{
		"mode": mode, "concurrency": concurrency,
		"throughput": throughput, "t2_p50": t2p50, "t2_p95": t2p95,
		"success": success, "total": concurrency,
	})
	resultsMu.Unlock()
}

// runViewTest fires `rps` view requests for 30 seconds and measures latency.
func runViewTest(ctx context.Context, runID string, rps int) {
	broadcast(SSEEvent{Type: "progress", RunID: runID,
		Msg: "🔑 Đăng nhập & chuẩn bị video mẫu...", Pct: 5})

	token, err := registerAndLogin(ctx, "views")
	if err != nil {
		broadcast(SSEEvent{Type: "progress", RunID: runID,
			Msg: "❌ " + err.Error(), Pct: 100})
		broadcast(SSEEvent{Type: "done", RunID: runID, Pass: boolPtr(false)})
		return
	}

	// Use first public video or upload one
	videoID := os.Getenv("BENCH_VIDEO_ID")
	if videoID == "" {
		rb, _, _ := get(ctx, backendURL()+"/v1/videos?limit=1", token)
		var list struct {
			Data   []struct{ ID string `json:"id"` } `json:"data"`
			Videos []struct{ ID string `json:"id"` } `json:"videos"`
		}
		json.Unmarshal(rb, &list)
		if len(list.Data) > 0 {
			videoID = list.Data[0].ID
		} else if len(list.Videos) > 0 {
			videoID = list.Videos[0].ID
		}
	}
	if videoID == "" {
		broadcast(SSEEvent{Type: "progress", RunID: runID,
			Msg: "❌ Không tìm thấy video. Set BENCH_VIDEO_ID.", Pct: 100})
		broadcast(SSEEvent{Type: "done", RunID: runID, Pass: boolPtr(false)})
		return
	}

	base := backendURL()
	duration := 10 * time.Second
	interval := time.Second / time.Duration(rps)
	deadline := time.Now().Add(duration)

	var (
		latencies []float64
		latMu     sync.Mutex
		total     int64
		errors    int64
	)

	broadcast(SSEEvent{Type: "progress", RunID: runID,
		Msg: fmt.Sprintf("🔥 Bắn %d req/s trong 10 giây vào video %s...", rps, videoID[:8]), Pct: 20})

	sem := make(chan struct{}, rps*2)
	lastProgress := time.Now()

	for time.Now().Before(deadline) {
		select {
		case <-ctx.Done():
			goto done
		default:
		}
		sem <- struct{}{}
		go func() {
			defer func() { <-sem }()
			start := time.Now()
			reqCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
			defer cancel()
			_, code, err := jsonPost(reqCtx, base+"/v1/videos/"+videoID+"/views", token,
				map[string]string{"ticket": "bench"})
			lat := time.Since(start).Seconds() * 1000 // ms
			atomic.AddInt64(&total, 1)
			if err != nil || (code != 200 && code != 425 && code != 429) {
				atomic.AddInt64(&errors, 1)
			}
			latMu.Lock()
			latencies = append(latencies, lat)
			latMu.Unlock()
		}()
		time.Sleep(interval)

		if time.Since(lastProgress) >= 500*time.Millisecond {
			lastProgress = time.Now()
			elapsed := time.Since(deadline.Add(-duration))
			pct := 20 + int(elapsed.Seconds()/duration.Seconds()*70)
			if pct > 89 {
				pct = 89
			}
			broadcast(SSEEvent{Type: "progress", RunID: runID,
				Msg: fmt.Sprintf("⚡ %d req gửi, %.0f%% hoàn thành...",
					atomic.LoadInt64(&total), elapsed.Seconds()/duration.Seconds()*100), Pct: pct})
		}
	}

done:
	// wait for in-flight
	for i := 0; i < cap(sem); i++ {
		sem <- struct{}{}
	}

	latMu.Lock()
	sort.Float64s(latencies)
	p95 := percentile(latencies, 95)
	p50 := percentile(latencies, 50)
	latMu.Unlock()

	tot := atomic.LoadInt64(&total)
	errs := atomic.LoadInt64(&errors)
	errPct := 0.0
	if tot > 0 {
		errPct = float64(errs) / float64(tot) * 100
	}

	broadcast(SSEEvent{Type: "progress", RunID: runID, Msg: "📊 Đang tính kết quả...", Pct: 92})
	broadcast(SSEEvent{Type: "metric", RunID: runID, Metric: "view_p50", Value: math.Round(p50*10) / 10, Unit: "ms"})
	broadcast(SSEEvent{Type: "metric", RunID: runID, Metric: "view_p95", Value: math.Round(p95*10) / 10, Unit: "ms"})
	broadcast(SSEEvent{Type: "metric", RunID: runID, Metric: "view_error_pct", Value: math.Round(errPct*100) / 100, Unit: "%"})
	broadcast(SSEEvent{Type: "metric", RunID: runID, Metric: "view_total", Value: tot, Unit: "req"})

	pass := p95 <= 50 && errPct <= 1
	broadcast(SSEEvent{Type: "progress", RunID: runID, Msg: "✅ Hoàn thành!", Pct: 100})
	broadcast(SSEEvent{Type: "done", RunID: runID, Pass: boolPtr(pass)})
}

// ---------------------------------------------------------------------------
// HTTP handlers
// ---------------------------------------------------------------------------

func findHTML() ([]byte, error) {
	// Try paths relative to various working directories
	candidates := []string{
		"bench/dashboard/index.html",
		"../../dashboard/index.html",
		"../dashboard/index.html",
		"dashboard/index.html",
	}
	for _, p := range candidates {
		if b, err := os.ReadFile(p); err == nil {
			return b, nil
		}
	}
	// Also try relative to executable
	if exe, err := os.Executable(); err == nil {
		base := filepath.Dir(exe)
		for _, rel := range []string{"bench/dashboard/index.html", "../../dashboard/index.html"} {
			if b, err2 := os.ReadFile(filepath.Join(base, rel)); err2 == nil {
				return b, nil
			}
		}
	}
	return nil, fmt.Errorf("index.html not found; run from project root")
}

func main() {
	mux := http.NewServeMux()

	// Serve dashboard HTML
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/" {
			http.NotFound(w, r)
			return
		}
		content, err := findHTML()
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Write(content)
	})

	// Trigger a benchmark run
	mux.HandleFunc("/api/run", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		var req BenchmarkRequest
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		if req.Concurrency <= 0 {
			req.Concurrency = 1
		}
		runID := fmt.Sprintf("run-%d", time.Now().UnixMilli())
		go func() {
			ctx := context.Background()
			switch req.Test {
			case "transcode":
				runTranscodeTest(ctx, runID, req.Concurrency, req.Mode)
			case "views":
				runViewTest(ctx, runID, req.Concurrency)
			default:
				broadcast(SSEEvent{Type: "done", RunID: runID, Pass: boolPtr(false)})
			}
		}()
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]string{"runId": runID, "status": "started"})
	})

	// SSE stream
	mux.HandleFunc("/api/stream", func(w http.ResponseWriter, r *http.Request) {
		flusher, ok := w.(http.Flusher)
		if !ok {
			http.Error(w, "SSE not supported", http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "text/event-stream")
		w.Header().Set("Cache-Control", "no-cache")
		w.Header().Set("Connection", "keep-alive")
		w.Header().Set("Access-Control-Allow-Origin", "*")

		ch := make(chan SSEEvent, 32)
		addClient(ch)
		defer removeClient(ch)

		// send heartbeat every 15s to keep connection alive
		ticker := time.NewTicker(15 * time.Second)
		defer ticker.Stop()

		for {
			select {
			case <-r.Context().Done():
				return
			case <-ticker.C:
				fmt.Fprintf(w, ": heartbeat\n\n")
				flusher.Flush()
			case ev := <-ch:
				data, _ := json.Marshal(ev)
				fmt.Fprintf(w, "data: %s\n\n", data)
				flusher.Flush()
			}
		}
	})

	// Historical results
	mux.HandleFunc("/api/results", func(w http.ResponseWriter, r *http.Request) {
		resultsMu.RLock()
		defer resultsMu.RUnlock()
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(resultsStore)
	})

	// Upload test video via multipart (helper endpoint)
	mux.HandleFunc("/api/upload-sample", func(w http.ResponseWriter, r *http.Request) {
		_ = multipart.NewReader // keep import used
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]string{"msg": "Set BENCH_VIDEO env var to a local .mp4 path"})
	})

	port := os.Getenv("BENCH_PORT")
	if port == "" {
		port = "9090"
	}
	log.Printf("🚀 PipeVid Benchmark Dashboard → http://localhost:%s", port)
	log.Printf("   Backend: %s", backendURL())
	log.Fatal(http.ListenAndServe(":"+port, mux))
}
