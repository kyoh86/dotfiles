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

// These two handlers still run inside Denops. Read their ports from the
// target editor so a proxy restart needs no on-disk registry or HTTP callback.
func (e *editor) denopsPorts() (ports [2]int, err error) {
	err = e.request("nvim_eval", &ports, "[get(g:, 'nvim_proxy_rpc_port', 0), get(g:, 'nvim_proxy_dirty_bufs_port', 0)]")
	return
}

func denopsURL(port int, path string) string {
	if port < 1 || port > 65535 {
		return ""
	}
	return fmt.Sprintf("http://127.0.0.1:%d%s", port, path)
}

func (e *editor) denops(w http.ResponseWriter, r *http.Request) {
	ports, err := e.denopsPorts()
	if err != nil {
		reply(w, 502, "error", "Neovim unavailable")
		return
	}
	url := denopsURL(ports[0], "/rpc")
	if r.URL.Path == "/dirty-bufs" {
		url = denopsURL(ports[1], "/")
	}
	if url == "" {
		reply(w, 404, "error", "Denops handler unavailable")
		return
	}

	// A pre-commit confirmation or an MCP operation can outlive an editor RPC.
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
		for _, path := range []string{"/getreg", "/setreg", "/open", "/scratch", "/env", "/notify", "/focus-edge"} {
			routes[path] = "MessagePack-RPC"
		}
		ports, err := value.(*editor).denopsPorts()
		if err == nil {
			if url := denopsURL(ports[0], "/rpc"); url != "" {
				routes["/rpc"] = url
			}
			if url := denopsURL(ports[1], "/"); url != "" {
				routes["/dirty-bufs"] = url
			}
			records = append(records, record{PID: key.(int), Routes: routes})
		}
		return true
	})
	sort.Slice(records, func(i, j int) bool { return records[i].PID < records[j].PID })
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	json.NewEncoder(w).Encode(records)
}
