#!/bin/bash
# stop-hotspot.sh - Stop FSD intercept services (Linux/Raspberry Pi)
#
# Usage:
#   sudo ./stop-hotspot.sh              # Stop services, keep hotspot
#   sudo ./stop-hotspot.sh --all        # Stop everything including hotspot

set -e

WLAN_INTERFACE="wlan0"
INSTALL_DIR="/opt/fsd-mitm"

# Colors
GREEN='\033[0;32m'
RED='\033[0;31m'
CYAN='\033[0;36m'
NC='\033[0m'

check_root() {
    if [ "$EUID" -ne 0 ]; then
        echo -e "${RED}This script must be run as root${NC}"
        exit 1
    fi
}

stop_intercept() {
    echo -e "${CYAN}Stopping intercept services...${NC}"
    
    # Stop Python processes
    pkill -f "dns_sink.py" 2>/dev/null || true
    pkill -f "mitmdump.*fsd_mock" 2>/dev/null || true
    pkill -f "fsd_panel.py" 2>/dev/null || true
    pkill -f "cli.py start" 2>/dev/null || true
    
    sleep 1
    echo -e "${GREEN}✓${NC} Intercept services stopped"
}

stop_dnsmasq() {
    echo -e "${CYAN}Stopping DHCP/DNS...${NC}"
    pkill dnsmasq 2>/dev/null || true
    echo -e "${GREEN}✓${NC} DHCP/DNS stopped"
}

stop_hotspot() {
    echo -e "${CYAN}Stopping Wi-Fi hotspot...${NC}"
    pkill hostapd 2>/dev/null || true
    
    # Reset interface
    ip link set "$WLAN_INTERFACE" down 2>/dev/null || true
    
    echo -e "${GREEN}✓${NC} Hotspot stopped"
}

cleanup_network() {
    echo -e "${CYAN}Cleaning up network rules...${NC}"
    
    # Flush iptables rules
    iptables -t nat -F POSTROUTING 2>/dev/null || true
    iptables -F FORWARD 2>/dev/null || true
    
    # Disable IP forwarding
    echo 0 > /proc/sys/net/ipv4/ip_forward
    
    echo -e "${GREEN}✓${NC} Network cleaned up"
}

main() {
    echo -e "\n${CYAN}===== Stopping FSD Intercept =====${NC}\n"
    
    check_root
    
    stop_intercept
    stop_dnsmasq
    
    if [ "$1" = "--all" ] || [ "$1" = "-a" ]; then
        stop_hotspot
        cleanup_network
    fi
    
    echo -e "\n${GREEN}✓ Services stopped${NC}"
    echo -e "Vehicle will reconnect to original Wi-Fi within ~1 minute.\n"
}

main "$@"
