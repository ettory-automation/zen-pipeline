#!/bin/bash
# ==============================================================================
# Health Check Script: Health Check and Self Healing Zen Postinstall
# ==============================================================================
set -eou pipefail

RED="\033[0;31m"
GREEN="\033[0;32m"
YELLOW="\033[0;33m"
CYAN="\033[0;36m"
NC="\033[0m"

echo -e "${CYAN}[*] Starting Zen Kernel Performance Audit...${NC}"

# 1. Kernel Version Check
CURRENT_KVER=$(uname -r)
if [[ "$CURRENT_KVER" == *"zen"* ]]; then
    echo -e "${GREEN}[OK] Zen Kernel active: $CURRENT_KVER${NC}"
else
    echo -e "${RED}[!] FATAL: Zen Kernel NOT in use! Current: $CURRENT_KVER${NC}"
    exit 1
fi

# 2. Traffic Control (FQ) - REAL TIME
echo -e "${CYAN}[*] Auditing Network Queuing (FQ)...${NC}"
ACTIVE_IFACE=$(ip route get 8.8.8.8 2>/dev/null | grep -Po '(?<=dev )(\S+)' || echo "eth0")

for dev in $(ls /sys/class/net/ | grep -v lo); do
    sudo tc qdisc replace dev "$dev" root fq 2>/dev/null && \
    echo -e "${GREEN}[OK] FQ applied on: $dev${NC}" || true
done

# 3. ZRAM Audit
echo -e "${CYAN}[*] Auditing ZRAM status...${NC}"
ZRAM_SIZE=$(zramctl --noheadings --output DISKSIZE | head -n 1 || echo "0")
if [[ "$ZRAM_SIZE" == *"12G"* ]] || [[ "$ZRAM_SIZE" == *"11."* ]]; then
    echo -e "${GREEN}[OK] ZRAM is healthy ($ZRAM_SIZE)${NC}"
else
    echo -e "${YELLOW}[!] ZRAM size mismatch: $ZRAM_SIZE (Expected ~12G)${NC}"
fi

# 4. CPU Driver Audit (P-State)
echo -e "${CYAN}[*] Auditing CPU Scaling Driver...${NC}"
if [ -f /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver ]; then
    DRIVER=$(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver)
    if [ "$DRIVER" == "amd-pstate-epp" ] || [ "$DRIVER" == "amd-pstate" ]; then
        echo -e "${GREEN}[OK] AMD P-State Active: $DRIVER${NC}"
    else
        echo -e "${YELLOW}[!] Driver is $DRIVER. Expected amd-pstate.${NC}"
    fi
fi

echo -e "\n${GREEN}[Final Results]${NC}"
FINAL_BBR=$(sysctl -n net.ipv4.tcp_congestion_control)
FINAL_QDISC=$(tc qdisc show dev "$ACTIVE_IFACE" 2>/dev/null | awk '{print $2}' | head -n 1)

echo -e "TCP Algorithm:  ${CYAN}$FINAL_BBR${NC}"
echo -e "Active QDISC:   ${CYAN}$FINAL_QDISC${NC}"

if [[ "$FINAL_BBR" == "bbr" ]] && [[ "$FINAL_QDISC" == "fq" ]]; then
    echo -e "${GREEN}[SUCCESS] High-Performance Networking is ACTIVE!${NC}"
else
    echo -e "${RED}[FAIL] Optimization mismatch detected.${NC}"
fi