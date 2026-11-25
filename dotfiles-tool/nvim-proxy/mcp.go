package main

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/google/jsonschema-go/jsonschema"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

func tmuxPID(ctx context.Context, session string) (int, error) {
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	// A closed session must not resolve to another session sharing its prefix.
	target := "=" + strings.TrimPrefix(session, "=")
	candidates := []string{"tmux"}
	if home, err := os.UserHomeDir(); err == nil {
		candidates = append(candidates, filepath.Join(home, ".local/bin/tmux"))
	}
	candidates = append(candidates, "/usr/bin/tmux", "/bin/tmux", "/opt/homebrew/bin/tmux", "/usr/local/bin/tmux")
	for _, name := range candidates {
		command, err := exec.LookPath(name)
		if err != nil {
			continue
		}
		out, err := exec.CommandContext(ctx, command, "show-environment", "-t", target, "NVIM_PID").Output()
		value, found := strings.CutPrefix(strings.TrimSpace(string(out)), "NVIM_PID=")
		pid, parseErr := strconv.Atoi(value)
		if err == nil && found && parseErr == nil && pid > 0 {
			return pid, nil
		}
	}
	return 0, fmt.Errorf("tmux session %q has no NVIM_PID", session)
}

type mcpProxy struct {
	base   string
	client *http.Client
}

func (p *mcpProxy) instances(ctx context.Context, current int) (any, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, p.base+"/routes", nil)
	if err != nil {
		return nil, err
	}
	resp, err := p.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return nil, fmt.Errorf("nvim-proxy routes: %s", resp.Status)
	}
	var records []routeRecord
	if err := json.NewDecoder(resp.Body).Decode(&records); err != nil {
		return nil, err
	}
	type instance struct {
		routeRecord
		HasRPC  bool `json:"hasRpc"`
		Current bool `json:"current,omitempty"`
	}
	list := make([]instance, 0, len(records))
	for _, r := range records {
		if r.Routes["/rpc"] != "" {
			list = append(list, instance{routeRecord: r, HasRPC: true, Current: r.PID == current})
		}
	}
	return map[string]any{"instances": list}, nil
}

func (p *mcpProxy) call(ctx context.Context, req *mcp.CallToolRequest, args map[string]any) (*mcp.CallToolResult, any, error) {
	session := args["tmux_session"].(string) // validated against the public tool schema
	delete(args, "tmux_session")
	pid, err := tmuxPID(ctx, session)
	if req.Params.Name == "nvim_instances" {
		list, err := p.instances(ctx, pid)
		return nil, list, err
	}
	if err != nil {
		return nil, nil, err
	}
	body, err := json.Marshal(map[string]any{"tool": req.Params.Name, "arguments": args})
	if err != nil {
		return nil, nil, err
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, p.base+"/rpc", bytes.NewReader(body))
	if err != nil {
		return nil, nil, err
	}
	request.Header.Set("Content-Type", "application/json")
	request.Header.Set("X-Nvim-Pid", strconv.Itoa(pid))
	resp, err := p.client.Do(request)
	if err != nil {
		return nil, nil, err
	}
	defer resp.Body.Close()
	var reply struct {
		OK     bool
		Result json.RawMessage
		Error  string
	}
	if err := json.NewDecoder(resp.Body).Decode(&reply); err != nil {
		return nil, nil, fmt.Errorf("nvim RPC (%s): %w", resp.Status, err)
	}
	if resp.StatusCode != 200 || !reply.OK {
		return nil, nil, fmt.Errorf("nvim RPC (%s): %s", resp.Status, reply.Error)
	}
	return nil, reply.Result, nil
}

func runMCP(port int) error {
	if port == 0 {
		port = 37126
		if n, err := strconv.Atoi(os.Getenv("NVIM_MCP_PROXY_PORT")); err == nil && n > 0 && n <= 65535 {
			port = n
		}
	}
	base := strings.TrimRight(os.Getenv("NVIM_PROXY_URL"), "/")
	if base == "" {
		base = "http://127.0.0.1:37125"
	}
	proxy := &mcpProxy{base: base, client: &http.Client{Timeout: time.Minute}}
	tools, err := loadTools()
	if err != nil {
		return err
	}
	server := mcp.NewServer(&mcp.Implementation{Name: "nvim-mcp-proxy", Version: "0.1.0"}, nil)
	for _, def := range tools {
		input := def.Input.CloneSchemas()
		if input.Properties == nil {
			input.Properties = make(map[string]*jsonschema.Schema)
		}
		input.Properties["tmux_session"] = &jsonschema.Schema{Type: "string", MinLength: new(1)}
		input.Required = append(input.Required, "tmux_session")
		description := def.Description
		if def.Name != "nvim_instances" {
			description += " Resolves the target Neovim from the given tmux_session."
		}
		mcp.AddTool(server, &mcp.Tool{Name: def.Name, Title: def.Title, Description: description, InputSchema: input, OutputSchema: def.Output}, proxy.call)
	}
	mux := http.NewServeMux()
	mux.Handle("/mcp", mcp.NewStreamableHTTPHandler(func(*http.Request) *mcp.Server { return server }, &mcp.StreamableHTTPOptions{JSONResponse: true}))
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, _ *http.Request) { reply(w, 200, "status", "ok") })
	s := &http.Server{Addr: fmt.Sprintf("127.0.0.1:%d", port), Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	return s.ListenAndServe()
}
