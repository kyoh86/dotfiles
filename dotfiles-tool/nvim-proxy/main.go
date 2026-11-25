// nvim-proxy serves local HTTP clients over Neovim's MessagePack-RPC channels.
package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/neovim/go-client/msgpack/rpc"
)

const rpcTimeout = 1500 * time.Millisecond // the tmux client waits up to 2s

type editor struct {
	conn         net.Conn
	rpc          *rpc.Endpoint
	channelID    int
	disconnected chan struct{}
	choices      sync.Map // confirmation ID -> chan bool
}

func (e *editor) request(method string, result any, args ...any) error {
	return e.requestWithin(rpcTimeout, method, result, args...)
}

func (e *editor) requestWithin(limit time.Duration, method string, result any, args ...any) error {
	// A stalled editor also stalls writes to its socket. Closing it wakes all
	// pending requests and lets the editor register a fresh channel.
	timeout := time.AfterFunc(limit, func() { e.conn.Close() })
	defer timeout.Stop()
	return e.rpc.Call(method, result, args...)
}

type proxy struct {
	editors sync.Map // PID -> *editor
	tools   map[string]toolDefinition
}

func (p *proxy) attach(conn net.Conn) {
	defer conn.Close()
	endpoint, err := rpc.NewEndpoint(conn, conn, conn, rpc.WithLogf(log.Printf))
	if err != nil {
		return
	}
	e := &editor{conn: conn, rpc: endpoint, disconnected: make(chan struct{})}
	if err := endpoint.Register("dirty_bufs_choice", func(id string, allow bool) {
		if ch, ok := e.choices.LoadAndDelete(id); ok {
			ch.(chan bool) <- allow
		}
	}); err != nil {
		return
	}
	go func() {
		endpoint.Serve()
		close(e.disconnected)
	}()
	var info struct {
		ID       int `msgpack:",array"`
		Metadata any `msgpack:"-"`
	}
	if err := e.request("nvim_get_api_info", &info); err != nil {
		return
	}
	e.channelID = info.ID
	var pid int
	if err := e.request("nvim_call_function", &pid, "getpid", []string{}); err != nil || pid <= 0 {
		return
	}
	if old, ok := p.editors.Swap(pid, e); ok {
		old.(*editor).conn.Close()
	}
	<-e.disconnected
	p.editors.CompareAndDelete(pid, e)
}

var registerName = regexp.MustCompile(`^["*+0-9A-Za-z._:%#/@-]$`)

func reply(w http.ResponseWriter, status int, key string, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(map[string]any{key: value})
}

func (p *proxy) withEditor(handler func(*editor, http.ResponseWriter, *http.Request)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		pid, err := strconv.Atoi(r.Header.Get("X-Nvim-Pid"))
		if err != nil || pid <= 0 {
			reply(w, 400, "error", "NVIM_PID is required")
			return
		}
		target, ok := p.editors.Load(pid)
		if !ok {
			reply(w, 404, "error", fmt.Sprintf("Unknown Neovim PID: %d", pid))
			return
		}
		handler(target.(*editor), w, r)
	}
}

func (e *editor) getreg(w http.ResponseWriter, r *http.Request) {
	var body struct{ Register string }
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 4096))
	if err != nil || json.Unmarshal(data, &body) != nil || !registerName.MatchString(body.Register) {
		reply(w, 400, "error", "Invalid register")
		return
	}
	var value string
	if err := e.request("nvim_call_function", &value, "getreg", []string{body.Register}); err != nil {
		reply(w, 502, "error", "Neovim register unavailable")
		return
	}
	reply(w, 200, "value", value)
}

// A selection or a capture may include the whole tmux scrollback.
const maxTextBody = 64 << 20

func decodeRequest(w http.ResponseWriter, r *http.Request, kind string, limit int64, dest any) bool {
	data, err := io.ReadAll(http.MaxBytesReader(w, r.Body, limit))
	var tooLarge *http.MaxBytesError
	if errors.As(err, &tooLarge) {
		reply(w, 413, "error", kind+" request too large")
		return false
	}
	if err != nil || json.Unmarshal(data, dest) != nil {
		reply(w, 400, "error", "Invalid "+strings.ToLower(kind)+" request")
		return false
	}
	return true
}

func (e *editor) setreg(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Register string
		Value    *string
	}
	if !decodeRequest(w, r, "Register", maxTextBody, &body) {
		return
	}
	if !registerName.MatchString(body.Register) {
		reply(w, 400, "error", "Invalid register request")
		return
	}
	if body.Value == nil {
		reply(w, 400, "error", "Invalid value")
		return
	}
	var result int
	if err := e.request("nvim_call_function", &result, "setreg", []string{body.Register, *body.Value, "v"}); err != nil || result != 0 {
		reply(w, 502, "error", "Neovim register write failed")
		return
	}
	reply(w, 200, "ok", true)
}

func (e *editor) scratch(w http.ResponseWriter, r *http.Request) {
	var body map[string]any
	if !decodeRequest(w, r, "Scratch", maxTextBody, &body) {
		return
	}
	text, ok := body["text"].(string)
	if !ok {
		reply(w, 400, "error", "Invalid scratch request")
		return
	}
	capture := map[string]string{"text": text}
	for _, key := range []string{"kind", "format", "pane", "cwd", "title"} {
		capture[key], _ = body[key].(string)
	}
	const openCapture = "require('kyoh86.conf.tmux_capture').open(...)"
	if err := e.request("nvim_exec_lua", nil, openCapture, []map[string]string{capture}); err != nil {
		reply(w, 502, "error", "Neovim could not open the capture")
		return
	}
	reply(w, 200, "ok", true)
}

func listenUnix(path string) (net.Listener, error) {
	if info, err := os.Lstat(path); err == nil && info.Mode()&os.ModeSocket != 0 {
		if err := os.Remove(path); err != nil {
			return nil, err
		}
	}
	return net.Listen("unix", path)
}

func run(port int) error {
	if port < 1 || port > 65535 {
		return fmt.Errorf("invalid port %d", port)
	}
	// Own the HTTP port before reclaiming a socket left by a previous process.
	httpListener, err := net.Listen("tcp4", fmt.Sprintf("127.0.0.1:%d", port))
	if err != nil {
		return err
	}
	defer httpListener.Close()
	base := os.Getenv("XDG_RUNTIME_DIR")
	if base == "" {
		base = "/tmp"
	}
	dir := filepath.Join(base, fmt.Sprintf("nvim-proxy-%d", os.Getuid()))
	if err := os.Mkdir(dir, 0700); err != nil && !errors.Is(err, os.ErrExist) {
		return err
	}
	info, err := os.Lstat(dir)
	if err != nil {
		return err
	}
	if !info.IsDir() || info.Mode().Perm() != 0700 || info.Sys().(*syscall.Stat_t).Uid != uint32(os.Getuid()) {
		return fmt.Errorf("expected a private socket directory owned by this user: %s", dir)
	}
	rpcListener, err := listenUnix(filepath.Join(dir, fmt.Sprintf("%d.sock", port)))
	if err != nil {
		return err
	}
	defer rpcListener.Close()
	privateListener, err := listenUnix(filepath.Join(dir, fmt.Sprintf("%d.http.sock", port)))
	if err != nil {
		return err
	}
	defer privateListener.Close()

	tools, err := loadTools()
	if err != nil {
		return err
	}
	p := &proxy{tools: tools}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, _ *http.Request) { reply(w, 200, "status", "ok") })
	mux.HandleFunc("GET /routes", p.routes)
	mux.HandleFunc("POST /register", func(w http.ResponseWriter, _ *http.Request) {
		reply(w, http.StatusGone, "error", "Editors register over MessagePack-RPC")
	})
	mux.HandleFunc("POST /rpc", p.withEditor(p.callTool))
	mux.HandleFunc("POST /dirty-bufs", p.withEditor((*editor).dirtyBufs))
	mux.HandleFunc("POST /getreg", p.withEditor((*editor).getreg))
	mux.HandleFunc("POST /setreg", p.withEditor((*editor).setreg))
	mux.HandleFunc("POST /scratch", p.withEditor((*editor).scratch))
	mux.HandleFunc("POST /open", p.withEditor((*editor).open))
	mux.HandleFunc("POST /focus-edge", p.withEditor((*editor).focusEdge))
	env := p.withEditor((*editor).env)
	mux.HandleFunc("GET /env", env)
	mux.HandleFunc("POST /env", env)
	mux.HandleFunc("POST /notify", p.withEditor((*editor).notify))
	server := &http.Server{Handler: mux, ReadTimeout: 3 * time.Second, WriteTimeout: 3 * time.Second}
	defer server.Close()
	go func() {
		defer httpListener.Close()
		server.Serve(privateListener)
	}()
	go func() {
		defer httpListener.Close()
		for {
			conn, err := rpcListener.Accept()
			if err != nil {
				return
			}
			go p.attach(conn)
		}
	}()
	return server.Serve(httpListener)
}

func main() {
	mcpMode := flag.Bool("mcp", false, "serve the Codex MCP endpoint")
	port := flag.Int("port", 0, "loopback HTTP port (default 37125, MCP 37126)")
	flag.Parse()
	var err error
	if *mcpMode {
		err = runMCP(*port)
	} else {
		if *port == 0 {
			*port = 37125
		}
		err = run(*port)
	}
	if err != nil {
		log.Fatal(err)
	}
}
