package main

import (
	"context"
	"net"
	"os/exec"
	"path/filepath"
	"testing"
	"time"

	"github.com/neovim/go-client/nvim"
)

func TestEditorRPCConnection(t *testing.T) {
	if _, err := exec.LookPath("nvim"); err != nil {
		t.Skip("Neovim is required for the MessagePack-RPC compatibility test")
	}
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	defer cancel()
	dir := t.TempDir()
	socket := filepath.Join(dir, "nvim.sock")
	v, err := nvim.NewChildProcess(nvim.ChildProcessContext(ctx),
		nvim.ChildProcessArgs("--embed", "--headless", "-u", "NONE", "-i", "NONE", "--listen", socket),
		nvim.ChildProcessEnv([]string{"HOME=" + dir, "XDG_RUNTIME_DIR=" + dir}))
	if err != nil {
		t.Fatal(err)
	}
	defer v.Close()
	var pid int
	if err := v.Call("getpid", &pid); err != nil {
		t.Fatal(err)
	}

	var p proxy
	connect := func(previous *editor) (*editor, <-chan struct{}) {
		t.Helper()
		conn, err := net.Dial("unix", socket)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { conn.Close() })
		done := make(chan struct{})
		go func() {
			p.attach(conn)
			close(done)
		}()
		for {
			if current, ok := p.editors.Load(pid); ok && current.(*editor) != previous {
				return current.(*editor), done
			}
			select {
			case <-done:
				t.Fatal("peer disconnected before registration")
			case <-ctx.Done():
				t.Fatal("peer did not register")
			case <-time.After(5 * time.Millisecond):
			}
		}
	}

	first, firstDone := connect(nil)
	current, _ := connect(first)
	select {
	case <-firstDone:
	case <-ctx.Done():
		t.Fatal("old connection did not exit")
	}
	if registered, _ := p.editors.Load(pid); registered != current {
		t.Fatal("old connection removed its replacement")
	}

	// Test-only method on the real channel: Lua waits for Go, and Go needs
	// a response from the same Lua interpreter before answering the request.
	err = current.rpc.Register("test_peer_pid", func() (int, error) {
		var result int
		err := current.request("nvim_exec_lua", &result, "return vim.fn.getpid()", []any{})
		return result, err
	})
	if err != nil {
		t.Fatal(err)
	}
	var response int
	if err := v.ExecLua("return vim.rpcrequest(...)", &response, current.channelID, "test_peer_pid"); err != nil {
		t.Fatal(err)
	}
	if response != pid {
		t.Fatalf("nested RPC returned PID %d, want %d", response, pid)
	}
}
