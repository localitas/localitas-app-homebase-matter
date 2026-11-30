VENV := .venv
PYTHON := $(VENV)/bin/python
PORT ?= 9222
STORAGE ?= $(HOME)/.localitas/homebase/matter

.PHONY: help install dev stop test lint clean

help:
	@echo "homebase-matter — Matter sidecar for Localitas Homebase"
	@echo ""
	@echo "  make install                 install the locked dependencies into $(VENV) (uv sync --frozen)"
	@echo "  make dev                     run sidecar natively on port $(PORT)"
	@echo "  make stop                    kill running sidecar"
	@echo "  make test                    run tests"
	@echo "  make lint                    run gofmt equivalent (ruff + pyright stub)"

# Exactly what uv.lock says, as a Localitas release installs it (there with
# --no-dev); --frozen refuses to change the lock. There is no release of this
# repo of its own: core's release package carries it at a named commit.
install:
	@uv sync --frozen --quiet
	@echo "✅ dependencies installed"

dev: install
	@mkdir -p $(STORAGE) $(HOME)/.localitas/logs/homebase-matter
	@$(PYTHON) main.py --listen 127.0.0.1:$(PORT) --storage $(STORAGE)

stop:
	@-pkill -f "homebase-matter.*main.py" 2>/dev/null || true
	@-lsof -ti:$(PORT) | xargs -r kill -9 2>/dev/null || true
	@echo "✅ stopped"

test: install
	@$(VENV)/bin/pytest test_app.py -v

lint: install
	@$(VENV)/bin/python -m py_compile main.py app.py matter.py routes.py
	@echo "✅ syntax ok"

clean:
	@rm -rf $(VENV) __pycache__ .pytest_cache *.pyc dist
