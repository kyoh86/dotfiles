package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"sort"
	"time"
)

// The MCP handler still runs in Denops. Its editor publishes the current port.
func (e *editor) denopsURL() (string, error) {
	var port int
	if err := e.request("nvim_eval", &port, "get(g:, 'nvim_proxy_rpc_port', 0)"); err != nil {
		return "", err
	}
	if port < 1 || port > 65535 {
		return "", nil
	}
	return fmt.Sprintf("http://127.0.0.1:%d/rpc", port), nil
}

func (e *editor) denops(w http.ResponseWriter, r *http.Request) {
	url, err := e.denopsURL()
	if err != nil {
		reply(w, 502, "error", "Neovim unavailable")
		return
	}
	if url == "" {
		reply(w, 404, "error", "Denops handler unavailable")
		return
	}

	// An MCP operation can outlive an editor RPC.
	const timeout = time.Minute
	ctx, cancel := context.WithTimeout(r.Context(), timeout)
	defer cancel()
	http.NewResponseController(w).SetWriteDeadline(time.Now().Add(timeout))
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, http.MaxBytesReader(w, r.Body, maxTextBody))
	if err != nil {
		reply(w, 502, "error", "Invalid Denops endpoint")
		return
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := http.DefaultTransport.RoundTrip(req)
	if err != nil {
		reply(w, 502, "error", "Denops handler unavailable")
		return
	}
	defer resp.Body.Close()
	w.Header().Set("Content-Type", resp.Header.Get("Content-Type"))
	w.WriteHeader(resp.StatusCode)
	io.Copy(w, resp.Body)
}

func (p *proxy) routes(w http.ResponseWriter, _ *http.Request) {
	type record struct {
		PID    int               `json:"pid"`
		Routes map[string]string `json:"routes"`
	}
	records := make([]record, 0)
	p.editors.Range(func(key, value any) bool {
		routes := make(map[string]string)
		for _, path := range []string{"/getreg", "/setreg", "/open", "/scratch", "/env", "/notify", "/focus-edge", "/dirty-bufs"} {
			routes[path] = "MessagePack-RPC"
		}
		url, err := value.(*editor).denopsURL()
		if err == nil {
			if url != "" {
				routes["/rpc"] = url
			}
			records = append(records, record{PID: key.(int), Routes: routes})
		}
		return true
	})
	sort.Slice(records, func(i, j int) bool { return records[i].PID < records[j].PID })
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	json.NewEncoder(w).Encode(records)
}
