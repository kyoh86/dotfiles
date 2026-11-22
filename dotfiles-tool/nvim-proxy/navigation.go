package main

import (
	"net/http"
	"slices"
)

func (e *editor) open(w http.ResponseWriter, r *http.Request) {
	var body map[string]any
	if !decodeRequest(w, r, "Open", maxTextBody, &body) {
		return
	}
	target, _ := body["target"].(string)
	line, _ := body["line"].(string)
	column, _ := body["cursor_col"].(float64)
	var script string
	var args []any
	switch body["kind"] {
	case "file":
		split, ok := body["split"].(string)
		if !ok {
			split = "none"
		}
		if !slices.Contains([]string{"none", "left", "right", "leftmost", "rightmost", "above", "below", "top", "bottom", "tab"}, split) {
			reply(w, 400, "error", "Invalid split")
			return
		}
		cwd, _ := body["cwd"].(string)
		opener := map[string]any{"reuse": true, "split": split}
		if target == "" {
			script = "require('kyoh86.conf.open_buffer').open_buffer_at(...)"
			args = []any{line, column, opener, cwd}
		} else {
			script = "require('kyoh86.conf.open_buffer').open_buffer(...)"
			args = []any{target, opener, cwd}
		}
	case "extra":
		if target == "" {
			script = "require('kyoh86.conf.open_extra').open_extra_at(...)"
			args = []any{line, column}
		} else {
			script = "require('kyoh86.conf.open_extra').open_extra(...)"
			args = []any{target}
		}
	default:
		reply(w, 400, "error", "Invalid open request")
		return
	}
	if err := e.request("nvim_exec_lua", nil, script, args); err != nil {
		reply(w, 502, "error", "Neovim could not open the target")
		return
	}
	reply(w, 200, "ok", true)
}

func (e *editor) focusEdge(w http.ResponseWriter, r *http.Request) {
	var body struct{ Direction string }
	if !decodeRequest(w, r, "Focus", 4096, &body) {
		return
	}
	switch body.Direction {
	case "h", "j", "k", "l":
		const focus = "require('kyoh86.lib.tmux').focus_edge(...)"
		if err := e.request("nvim_exec_lua", nil, focus, []string{body.Direction}); err != nil {
			reply(w, 502, "error", "Neovim could not focus the edge window")
			return
		}
		reply(w, 200, "ok", true)
	default:
		reply(w, 400, "error", "Invalid direction")
	}
}
