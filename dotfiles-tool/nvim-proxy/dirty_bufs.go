package main

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"io"
	"net/http"
	"path/filepath"
	"time"
)

const confirmTimeout = 5 * time.Second // git/hooks/pre-commit

func (e *editor) dirtyBufs(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Dir   string
		Mode  string
		Limit *float64
	}
	if !decodeRequest(w, r, "Dirty buffers", 1<<20, &body) {
		return
	}
	if !filepath.IsAbs(body.Dir) {
		reply(w, 400, "error", "An absolute directory is required")
		return
	}
	body.Dir = filepath.Clean(body.Dir)
	if body.Mode == "status" {
		var result struct {
			Files     []string `json:"files" msgpack:"files"`
			Total     int      `json:"total" msgpack:"total"`
			Truncated bool     `json:"truncated" msgpack:"truncated"`
		}
		const status = "return require('kyoh86.lib.dirty_bufs').status(...)"
		result.Files = []string{}
		args := []any{body.Dir}
		if body.Limit != nil {
			args = append(args, *body.Limit)
		}
		if err := e.request("nvim_exec_lua", &result, status, args); err != nil {
			reply(w, 502, "error", "Neovim dirty buffers unavailable")
			return
		}
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		json.NewEncoder(w).Encode(result)
		return
	}

	// Wait for the user's choice outside the RPC call. Other editor operations
	// keep their normal deadlines and a late answer cannot authorize another commit.
	id := rand.Text()
	choice := make(chan bool, 1)
	e.choices.Store(id, choice)
	defer e.choices.Delete(id)
	ctx, cancel := context.WithTimeout(r.Context(), confirmTimeout)
	defer cancel()
	http.NewResponseController(w).SetWriteDeadline(time.Now().Add(confirmTimeout + rpcTimeout))
	const confirm = "return require('kyoh86.lib.dirty_bufs').confirm(...)"
	var state string
	if err := e.request("nvim_exec_lua", &state, confirm, []any{body.Dir, e.channelID, id, confirmTimeout.Milliseconds()}); err != nil {
		reply(w, 502, "error", "Neovim confirmation unavailable")
		return
	}
	if state == "pending" {
		state = "skip"
		select {
		case allow := <-choice:
			if allow && ctx.Err() == nil {
				state = "ok"
			}
		case <-e.disconnected:
			reply(w, 502, "error", "Neovim disconnected")
			return
		case <-ctx.Done():
			e.request("nvim_exec_lua", nil, "require('kyoh86.lib.dirty_bufs').cancel(...)", []string{id})
		}
	}
	if state != "ok" && state != "skip" {
		reply(w, 502, "error", "Invalid confirmation response")
		return
	}
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	io.WriteString(w, state)
}
