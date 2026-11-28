# Makefile for FSD Intercept Environment - Linux
# 
# Usage:
#   make install       - Install system (requires root)
#   make uninstall     - Remove system (requires root)
#   make check         - Check prerequisites
#   make start         - Start services (requires root)
#   make stop          - Stop services (requires root)
#   make status        - Check service status
#   make logs          - View live logs
#   make test          - Run tests

.PHONY: help install uninstall check start stop status restart logs enable disable test clean

help:
	@echo "FSD Intercept Environment - Linux"
	@echo ""
	@echo "Available targets:"
	@echo "  install      - Install system (requires root)"
	@echo "  uninstall    - Remove system (requires root)"
	@echo "  check        - Check prerequisites only"
	@echo "  start        - Start all services (requires root)"
	@echo "  stop         - Stop all services (requires root)"
	@echo "  restart      - Restart all services (requires root)"
	@echo "  status       - Check service status"
	@echo "  logs         - View live logs"
	@echo "  enable       - Enable auto-start at boot (requires root)"
	@echo "  disable      - Disable auto-start (requires root)"
	@echo "  test         - Run tests"
	@echo "  clean        - Clean temporary files"

install:
	@if [ "$$(id -u)" -ne 0 ]; then \
		echo "Error: install requires root (use sudo make install)"; \
		exit 1; \
	fi
	bash install-linux.sh

uninstall:
	@if [ "$$(id -u)" -ne 0 ]; then \
		echo "Error: uninstall requires root (use sudo make uninstall)"; \
		exit 1; \
	fi
	bash install-linux.sh --uninstall

check:
	@if [ "$$(id -u)" -ne 0 ]; then \
		echo "Error: check requires root (use sudo make check)"; \
		exit 1; \
	fi
	bash install-linux.sh --check

start:
	@if [ "$$(id -u)" -ne 0 ]; then \
		echo "Error: start requires root (use sudo make start)"; \
		exit 1; \
	fi
	@if [ -x /usr/local/bin/fsd-control ]; then \
		fsd-control start; \
	else \
		echo "Error: System not installed. Run 'sudo make install' first."; \
		exit 1; \
	fi

stop:
	@if [ "$$(id -u)" -ne 0 ]; then \
		echo "Error: stop requires root (use sudo make stop)"; \
		exit 1; \
	fi
	@if [ -x /usr/local/bin/fsd-control ]; then \
		fsd-control stop; \
	else \
		echo "Warning: System not installed, attempting to stop services..."; \
		bash app/stop-hotspot.sh --all || true; \
	fi

restart: stop
	@sleep 2
	@$(MAKE) start

status:
	@if [ -x /usr/local/bin/fsd-control ]; then \
		fsd-control status; \
	else \
		echo "System not installed. Services running from source:"; \
		bash app/start-hotspot.sh --status || true; \
	fi

logs:
	@if [ -x /usr/local/bin/fsd-control ]; then \
		fsd-control logs; \
	else \
		echo "Viewing logs from source directory..."; \
		tail -f app/logs/*.log 2>/dev/null || echo "No log files found"; \
	fi

enable:
	@if [ "$$(id -u)" -ne 0 ]; then \
		echo "Error: enable requires root (use sudo make enable)"; \
		exit 1; \
	fi
	@if [ -x /usr/local/bin/fsd-control ]; then \
		fsd-control enable; \
	else \
		echo "Error: System not installed. Run 'sudo make install' first."; \
		exit 1; \
	fi

disable:
	@if [ "$$(id -u)" -ne 0 ]; then \
		echo "Error: disable requires root (use sudo make disable)"; \
		exit 1; \
	fi
	@if [ -x /usr/local/bin/fsd-control ]; then \
		fsd-control disable; \
	else \
		echo "Error: System not installed."; \
		exit 1; \
	fi

test:
	@echo "Running tests..."
	@if [ -d .venv ]; then \
		.venv/bin/python -m pytest app/tests/ -v; \
	else \
		python3 -m pytest app/tests/ -v; \
	fi

clean:
	@echo "Cleaning temporary files..."
	@rm -rf app/logs/*.log
	@rm -rf app/__pycache__
	@rm -rf app/*/__pycache__
	@rm -rf .pytest_cache
	@rm -f /tmp/fsd-*.conf
	@echo "Done"

# Development targets
.PHONY: dev-install dev-start dev-stop

dev-install:
	@echo "Setting up development environment..."
	@if [ ! -d .venv ]; then \
		python3 -m venv .venv; \
	fi
	.venv/bin/pip install --upgrade pip
	.venv/bin/pip install -r app/requirements.txt
	@echo "Development environment ready. Activate with: source .venv/bin/activate"

dev-start:
	@if [ "$$(id -u)" -ne 0 ]; then \
		echo "Error: dev-start requires root (use sudo make dev-start)"; \
		exit 1; \
	fi
	@echo "Starting services from source (development mode)..."
	bash app/start-hotspot.sh

dev-stop:
	@if [ "$$(id -u)" -ne 0 ]; then \
		echo "Error: dev-stop requires root (use sudo make dev-stop)"; \
		exit 1; \
	fi
	@echo "Stopping development services..."
	bash app/stop-hotspot.sh --all
