package main

import (
	_ "embed"
	"encoding/json"
	"net/http"
	"sort"
	"time"

	"github.com/google/jsonschema-go/jsonschema"
)

//go:embed tools.json
var toolsJSON []byte

type toolDefinition struct {
	Name        string             `json:"name"`
	Title       string             `json:"title"`
	Description string             `json:"description"`
	Input       *jsonschema.Schema `json:"inputSchema"`
	Output      *jsonschema.Schema `json:"outputSchema"`
	arguments   *jsonschema.Resolved
}

func loadTools() (map[string]toolDefinition, error) {
	var defs []toolDefinition
	if err := json.Unmarshal(toolsJSON, &defs); err != nil {
		return nil, err
	}
	tools := make(map[string]toolDefinition, len(defs))
	for _, def := range defs {
		schema, err := def.Input.Resolve(nil)
		if err != nil {
			return nil, err
		}
		def.arguments = schema
		tools[def.Name] = def
	}
	return tools, nil
}

func (p *proxy) callTool(e *editor, w http.ResponseWriter, r *http.Request) {
	var body struct {
		Tool      string
		Arguments map[string]any
	}
	if !decodeRequest(w, r, "Tool", maxTextBody, &body) {
		return
	}
	if body.Tool == "" {
		reply(w, 400, "error", "tool is required")
		return
	}
	def, ok := p.tools[body.Tool]
	if !ok || body.Tool == "nvim_instances" {
		reply(w, 404, "error", "Unknown editor tool: "+body.Tool)
		return
	}
	if body.Arguments == nil {
		body.Arguments = map[string]any{}
	}
	if err := def.arguments.Validate(body.Arguments); err != nil {
		reply(w, 400, "error", err.Error())
		return
	}
	const dispatch = "local name, args = ...; return vim.json.encode(require('kyoh86.lib.mcp_tools')[name](args))"
	var result string
	http.NewResponseController(w).SetWriteDeadline(time.Now().Add(time.Minute + time.Second))
	if err := e.requestWithin(time.Minute, "nvim_exec_lua", &result, dispatch, []any{body.Tool, body.Arguments}); err != nil {
		reply(w, 502, "error", err.Error())
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	json.NewEncoder(w).Encode(map[string]any{"ok": true, "result": json.RawMessage(result)})
}

type routeRecord struct {
	PID    int               `json:"pid"`
	Routes map[string]string `json:"routes"`
}

func (p *proxy) routes(w http.ResponseWriter, _ *http.Request) {
	routes := make(map[string]string)
	for _, path := range []string{"/getreg", "/setreg", "/open", "/scratch", "/env", "/notify", "/focus-edge", "/dirty-bufs", "/rpc"} {
		routes[path] = "MessagePack-RPC"
	}
	records := make([]routeRecord, 0)
	p.editors.Range(func(key, _ any) bool {
		records = append(records, routeRecord{PID: key.(int), Routes: routes})
		return true
	})
	sort.Slice(records, func(i, j int) bool { return records[i].PID < records[j].PID })
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	json.NewEncoder(w).Encode(records)
}
