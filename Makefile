NVIM ?= nvim

.PHONY: test
test:
	$(NVIM) --headless -u NONE -n -c "luafile tests/run.lua"
