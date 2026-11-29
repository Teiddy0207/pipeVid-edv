package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"os"
	"os/exec"
	"sort"
	"strings"
	"time"
)

var logf = func(format string, a ...any) { fmt.Fprintf(os.Stderr, format+"\n", a...) }

func newClient() *http.Client {
	return &http.Client{
		Timeout: 45 * time.Minute, // the sync variant holds the request for the whole transcode
		Transport: &http.Transport{
			MaxIdleConns:        512,
			MaxIdleConnsPerHost: 512,
			MaxConnsPerHost:     0,
			// Shorter than the backend's keep-alive idle timeout: with 90 s the
			// client reused connections the server had already closed during the
			// 20 s pauses between runs, and the POST failed with EOF (B1 23/11,
			// B4 25/11 — 4 of 27 runs).
			IdleConnTimeout: 5 * time.Second,
		},
	}
}

// doRetryEOF sends req and, if a reused keep-alive connection turns out to be
// closed (EOF before any response), sends it once more on a fresh connection.
// Safe for the bench's POSTs: upload-url only adds a pending row, confirm-upload
// is idempotent by design.
func doRetryEOF(c *http.Client, req *http.Request) (*http.Response, error) {
	resp, err := c.Do(req)
	if err != nil && (errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF)) && req.GetBody != nil {
		logf("  %s %s: %v — retrying once on a new connection", req.Method, req.URL.Path, err)
		body, gerr := req.GetBody()
		if gerr != nil {
			return nil, err
		}
		req2 := req.Clone(req.Context())
		req2.Body = body
		req2.Close = true
		return c.Do(req2)
	}
	return resp, err
}

func postJSON(c *http.Client, url, token string, body any, out any) (int, error) {
	raw, _ := json.Marshal(body)
	req, err := http.NewRequest(http.MethodPost, url, bytes.NewReader(raw))
	if err != nil {
		return 0, err
	}
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := doRetryEOF(c, req)
	if err != nil {
		return 0, err
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(resp.Body)
	if out != nil && resp.StatusCode < 300 {
		if err := json.Unmarshal(data, out); err != nil {
			return resp.StatusCode, fmt.Errorf("decode %s: %w (%s)", url, err, truncate(string(data), 200))
		}
	}
	if resp.StatusCode >= 300 {
		return resp.StatusCode, fmt.Errorf("POST %s -> %d: %s", url, resp.StatusCode, truncate(string(data), 200))
	}
	return resp.StatusCode, nil
}

func truncate(s string, n int) string {
	if len(s) > n {
		return s[:n] + "…"
	}
	return s
}

// registerAndLogin creates a throwaway account and returns its access token.
func registerAndLogin(c *http.Client, api, prefix string) (string, error) {
	id := fmt.Sprintf("%s_%d", prefix, time.Now().UnixNano())
	email := id + "@bench.test"
	if _, err := postJSON(c, api+"/v1/auth/register", "", map[string]string{"username": id, "email": email, "password": "password123"}, nil); err != nil {
		return "", err
	}
	var login struct {
		Token string `json:"token"`
	}
	if _, err := postJSON(c, api+"/v1/auth/login", "", map[string]string{"email": email, "password": "password123"}, &login); err != nil {
		return "", err
	}
	if login.Token == "" {
		return "", fmt.Errorf("login returned no token")
	}
	return login.Token, nil
}

// sql runs one query in the compose Postgres and returns the trimmed output.
func sql(container, query string) (string, error) {
	out, err := exec.Command("docker", "exec", container, "psql", "-U", "user", "-d", "db", "-tAF", "|", "-c", query).CombinedOutput()
	if err != nil {
		return "", fmt.Errorf("psql: %v: %s", err, strings.TrimSpace(string(out)))
	}
	return strings.TrimSpace(string(out)), nil
}

// ---- statistics ----

type stats struct {
	N    int     `json:"n"`
	Min  float64 `json:"min"`
	P50  float64 `json:"p50"`
	P95  float64 `json:"p95"`
	P99  float64 `json:"p99"`
	Max  float64 `json:"max"`
	Mean float64 `json:"mean"`
}

// summarize uses the nearest-rank percentile (ceil(p*n)-th smallest), the
// definition k6 and most load tools report for small samples.
func summarize(xs []float64) stats {
	if len(xs) == 0 {
		return stats{}
	}
	s := append([]float64(nil), xs...)
	sort.Float64s(s)
	sum := 0.0
	for _, x := range s {
		sum += x
	}
	rank := func(p float64) float64 {
		i := int(math.Ceil(p*float64(len(s)))) - 1
		if i < 0 {
			i = 0
		}
		return s[i]
	}
	return stats{N: len(s), Min: s[0], P50: rank(0.50), P95: rank(0.95), P99: rank(0.99), Max: s[len(s)-1], Mean: round(sum/float64(len(s)), 2)}
}

func round(x float64, d int) float64 {
	p := math.Pow(10, float64(d))
	return math.Round(x*p) / p
}

func ms(d time.Duration) float64 { return round(float64(d)/float64(time.Millisecond), 2) }
