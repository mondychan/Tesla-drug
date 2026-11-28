# macOS / Linux Running Instructions

The original Windows PowerShell startup method is preserved. The new `app/cli.py` uses Python to manage three services in hotspot mode: 443 reverse proxy, DNS redirection, and 8900 dashboard.

## Install Dependencies

After extracting from macOS/Linux Release package, run the installation script in the project directory; it will create `.venv` and install Python dependencies:

```sh
./install.sh
```

You can also manually run `python3 -m venv .venv` and `.venv/bin/python -m pip install -r app/requirements.txt`.

## Configure Network

First use the system's network management tool to create a Wi-Fi hotspot and enable upstream network sharing. Confirm the hotspot interface has a fixed IPv4 address; hotspot clients' DNS requests need to be sent to this computer. Linux can use NetworkManager or hostapd, macOS can configure Internet Sharing in System Settings. Hotspot interface and upstream interface are managed by each operating system, `cli.py` will not modify network, routing, or firewall configuration.

## Start Services

Replace `10.42.0.1` in the command with your hotspot interface IPv4 address. 443 and 53 are privileged ports, so macOS/Linux need to run services with administrator privileges; start, status, and stop all use the same privilege level:

```sh
./fsd-mitm start --ip 10.42.0.1
./fsd-mitm status
./fsd-mitm stop
```

`fsd-mitm` will run service management commands via `sudo`. Windows Release package preserves `install.ps1` and "Quick-Install.cmd".

If vehicle IP is fixed, you can add `--car-ip 10.42.0.20`, dashboard will use it to show layer-2 connectivity status and 443 connection. Default ports are TCP 443, UDP 53, dashboard TCP 8900; can be adjusted with `--https-port`, `--dns-port`, and `--dashboard-port`.

Service logs and process records are in `app/logs/`. `stop` only stops processes that CLI recorded and whose command line still matches this project's service markers.

## Python Code Entry Points

- `app/cli.py`: `argparse` subcommands, virtual environment program path resolution, subprocess startup and status recording.
- `app/dns_sink.py`: `--bind` makes DNS only listen on hotspot interface address; default still listens on all IPv4 interfaces.
- `app/web/fsd_panel.py`: Selects connection status and `ping` command based on Windows, Linux, macOS; vehicle IP/MAC can be configured via environment variables.
- `app/requirements.txt`: Windows-specific dependencies marked with `sys_platform` conditions to avoid installing on macOS/Linux.

This entry point manages application services, does not automatically create hotspot, and does not automatically open system firewall. Users need to configure hotspot, sharing, client DNS, and inbound access rules before use.

Release packages do not include the pre-generated mitmproxy CA private key from the repository; CA will be generated locally on first startup. TLS interception will only work normally after trusting the newly generated CA on the vehicle.

Current macOS/Linux entry point only covers application services in hotspot mode; Windows `start_all.ps1` router mode, ARP redirection, and Windows hotspot management are still handled by original scripts.

## GitHub Actions

`.github/workflows/platform-smoke.yml` installs dependencies and runs `app/tests/platform_smoke.py` on `ubuntu-latest` and `macos-latest`, Python 3.12. Smoke test uses loopback address and temporary high ports, doesn't need administrator privileges, and won't modify system network settings; it verifies service startup, DNS answers, dashboard API, status query, and stop cleanup. Runs on push / pull request when `app/` or this document is modified, can also be triggered manually.

`.github/workflows/release-packages.yml` generates ZIP for Windows, TAR.GZ for macOS and Linux. When `v*` tag is pushed, it automatically creates GitHub Release and attaches all three packages; manually running this workflow only generates downloadable Actions artifact.
