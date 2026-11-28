#!/bin/bash
# test-linux.sh - Test Linux installation and services
# Usage: sudo bash test-linux.sh

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

PASS=0
FAIL=0
WARN=0

test_pass() {
    echo -e "  ${GREEN}✓${NC} $1"
    ((PASS++))
}

test_fail() {
    echo -e "  ${RED}✗${NC} $1"
    ((FAIL++))
}

test_warn() {
    echo -e "  ${YELLOW}⚠${NC} $1"
    ((WARN++))
}

echo -e "${CYAN}=== FSD Intercept Linux Installation Test ===${NC}\n"

# Test 1: Root check
echo "1. Checking permissions..."
if [ "$EUID" -eq 0 ]; then
    test_pass "Running as root"
else
    test_fail "Not running as root (use sudo)"
fi

# Test 2: System packages
echo -e "\n2. Checking system packages..."
for pkg in python3 hostapd dnsmasq iptables ip iw; do
    if command -v "$pkg" >/dev/null 2>&1; then
        test_pass "$pkg installed"
    else
        test_fail "$pkg not found"
    fi
done

# Test 3: Python version
echo -e "\n3. Checking Python version..."
PY_VERSION=$(python3 --version 2>&1 | cut -d' ' -f2)
PY_MAJOR=$(echo "$PY_VERSION" | cut -d'.' -f1)
PY_MINOR=$(echo "$PY_VERSION" | cut -d'.' -f2)
if [ "$PY_MAJOR" -eq 3 ] && [ "$PY_MINOR" -ge 10 ]; then
    test_pass "Python $PY_VERSION (OK)"
else
    test_fail "Python $PY_VERSION (need 3.10+)"
fi

# Test 4: Wireless interface
echo -e "\n4. Checking wireless interface..."
if ip link show wlan0 >/dev/null 2>&1; then
    test_pass "wlan0 exists"
    
    # Check AP mode support
    if iw list 2>/dev/null | grep -q "* AP"; then
        test_pass "AP mode supported"
    else
        test_fail "AP mode not supported"
    fi
else
    test_fail "wlan0 not found"
fi

# Test 5: Installation status
echo -e "\n5. Checking installation..."
if [ -d "/opt/fsd-mitm" ]; then
    test_pass "Installation directory exists"
    
    if [ -d "/opt/fsd-mitm/venv" ]; then
        test_pass "Python venv exists"
    else
        test_warn "Python venv not found"
    fi
    
    if [ -f "/usr/local/bin/fsd-control" ]; then
        test_pass "fsd-control command available"
    else
        test_warn "fsd-control not installed"
    fi
else
    test_warn "Not installed (run: sudo ./install-linux.sh)"
fi

# Test 6: Systemd services
echo -e "\n6. Checking systemd services..."
for service in fsd-mitm fsd-hotspot fsd-dnsmasq; do
    if [ -f "/etc/systemd/system/${service}.service" ]; then
        test_pass "${service}.service exists"
    else
        test_warn "${service}.service not found"
    fi
done

# Test 7: Configuration files
echo -e "\n7. Checking configuration..."
if [ -d "/etc/fsd-mitm" ]; then
    test_pass "Configuration directory exists"
    
    for conf in hostapd.conf dnsmasq.conf; do
        if [ -f "/etc/fsd-mitm/$conf" ]; then
            test_pass "$conf exists"
        else
            test_warn "$conf not found"
        fi
    done
else
    test_warn "Configuration directory not found"
fi

# Test 8: Network capabilities
echo -e "\n8. Checking network capabilities..."

# Check IP forwarding
if [ -f /proc/sys/net/ipv4/ip_forward ]; then
    FWD=$(cat /proc/sys/net/ipv4/ip_forward)
    if [ "$FWD" = "1" ]; then
        test_pass "IP forwarding enabled"
    else
        test_warn "IP forwarding disabled"
    fi
fi

# Check NAT support
if lsmod | grep -q "nf_nat"; then
    test_pass "NAT kernel module loaded"
else
    test_warn "NAT kernel module not loaded"
fi

# Test 9: Running services
echo -e "\n9. Checking running services..."
if pgrep hostapd >/dev/null; then
    test_pass "hostapd running"
else
    test_warn "hostapd not running"
fi

if pgrep dnsmasq >/dev/null; then
    test_pass "dnsmasq running"
else
    test_warn "dnsmasq not running"
fi

# Check ports
if ss -tlnp 2>/dev/null | grep -q ":443 "; then
    test_pass "Port 443 listening"
else
    test_warn "Port 443 not listening"
fi

if ss -tlnp 2>/dev/null | grep -q ":8900 "; then
    test_pass "Port 8900 (dashboard) listening"
else
    test_warn "Port 8900 not listening"
fi

if ss -ulnp 2>/dev/null | grep -q ":53 "; then
    test_pass "Port 53 (DNS) listening"
else
    test_warn "Port 53 not listening"
fi

# Test 10: Connectivity
echo -e "\n10. Checking connectivity..."
if ping -c 1 -W 2 8.8.8.8 >/dev/null 2>&1; then
    test_pass "Internet connectivity"
else
    test_fail "No internet connectivity"
fi

# Summary
echo -e "\n${CYAN}=== Test Summary ===${NC}"
echo -e "  ${GREEN}PASS: $PASS${NC}"
echo -e "  ${YELLOW}WARN: $WARN${NC}"
echo -e "  ${RED}FAIL: $FAIL${NC}"

if [ "$FAIL" -eq 0 ] && [ "$WARN" -eq 0 ]; then
    echo -e "\n${GREEN}✓ All tests passed! System ready.${NC}"
    exit 0
elif [ "$FAIL" -eq 0 ]; then
    echo -e "\n${YELLOW}⚠ System functional with warnings.${NC}"
    exit 0
else
    echo -e "\n${RED}✗ System has failures. Review output above.${NC}"
    exit 1
fi
