package main

import (
	"net"
	"net/http"
	"regexp"
	"strings"
)

var envName = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*$`)
var userEvent = regexp.MustCompile(`^[A-Za-z0-9_:+/=-]+$`)

// The loopback API exposes the editor settings used by vim-guise. Arbitrary
// named imports use the HTTP socket in the same private directory as RPC.
func (e *editor) env(w http.ResponseWriter, r *http.Request) {
	addr, _ := r.Context().Value(http.LocalAddrContextKey).(net.Addr)
	private := addr != nil && addr.Network() == "unix"
	w.Header().Set("Cache-Control", "no-store")
	query := r.URL.Query()
	raw := query["name"]
	for _, list := range query["names"] {
		raw = append(raw, strings.Split(list, ",")...)
	}
	if r.Method == http.MethodPost {
		var body struct{ Names []any }
		if !decodeRequest(w, r, "Environment", 1<<20, &body) {
			return
		}
		if body.Names == nil {
			reply(w, 400, "error", "Expected an array of names")
			return
		}
		for _, entry := range body.Names {
			if name, ok := entry.(string); ok {
				raw = append(raw, name)
			}
		}
	}

	names := make([]string, 0, len(raw))
	seen := make(map[string]bool)
	for _, name := range raw {
		name = strings.TrimSpace(name)
		if !envName.MatchString(name) || seen[name] {
			continue
		}
		if !private && name != "GUISE_ADDRESS" && name != "EDITOR" && name != "VISUAL" {
			reply(w, 403, "error", "Use the private HTTP socket for other environment variables")
			return
		}
		seen[name] = true
		names = append(names, name)
	}

	values := make(map[string]string)
	if len(names) > 0 {
		const readEnv = `local values = vim.empty_dict()
			for _, name in ipairs(...) do
				local value = vim.env[name]
				if value and value ~= "" then values[name] = value end
			end
			return values`
		if err := e.request("nvim_exec_lua", &values, readEnv, [][]string{names}); err != nil {
			reply(w, 502, "error", "Neovim environment unavailable")
			return
		}
	}
	reply(w, 200, "env", values)
}

func (e *editor) notify(w http.ResponseWriter, r *http.Request) {
	var body struct{ Event string }
	if !decodeRequest(w, r, "Notification", maxTextBody, &body) {
		return
	}
	if !userEvent.MatchString(body.Event) {
		reply(w, 400, "error", "Invalid event")
		return
	}
	opts := map[string]any{"pattern": body.Event, "modeline": false}
	if err := e.request("nvim_exec_autocmds", nil, "User", opts); err != nil {
		reply(w, 502, "error", "Neovim notification failed")
		return
	}
	reply(w, 200, "ok", true)
}
