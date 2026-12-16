dest/git-status-line: git-status-line/main.go
	go build -buildvcs=false -o dest/git-status-line ./git-status-line

dest/path-shorten: path-shorten/main.go
	go build -buildvcs=false -o dest/path-shorten ./path-shorten

dest/nvim-tools: nvim-tools/*.go go.mod go.sum
	go build -buildvcs=false -o dest/nvim-tools ./nvim-tools

.PHONY: install
install: \
 dest/git-status-line \
 dest/path-shorten \
 dest/nvim-tools
