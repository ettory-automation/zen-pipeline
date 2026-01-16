#!/bin/bash
# ==============================================================================
# Rollback Script: Revert Zen Performance Tweaks
# ==============================================================================

RED="\033[0;31m"
GREEN="\033[0;32m"
CLEAR_COLOR="\033[0m"

echo -e "${RED}[*] Removing custom performance configurations...${CLEAR_COLOR}"

FILES=(
    "/etc/sysctl.d/99-zen-performance.conf"
    "/etc/security/limits.d/99-file-descriptors-extensor.conf"
    "/etc/systemd/zram-generator.conf.d/99-zen-zram.conf"
    "/etc/modules-load.d/bbr.conf"
)

for file in "${FILES[@]}"; do
    if [ -f "$file" ]; then
        sudo rm -fv "$file"
    fi
done

echo -e "${RED}[*] Reloading system daemons...${CLEAR_COLOR}"
sudo systemctl daemon-reload
sudo sysctl --system > /dev/null 2>&1

echo -e "${GREEN}[DONE] System configurations reverted to default.${CLEAR_COLOR}"
echo -e "${GREEN}[INFO] Note: The Zen Kernel itself remains installed in /boot.${CLEAR_COLOR}"