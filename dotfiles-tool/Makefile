.PHONY: install
install: dest/nvim-tools

dest/nvim-tools: nvim-tools/*.go go.mod go.sum
	go build -buildvcs=false -o dest/nvim-tools ./nvim-tools
