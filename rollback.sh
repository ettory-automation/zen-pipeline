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

echo -e "${RED}[*] Removing Zen Kernel binaries and modules...${CLEAR_COLOR}"

# 1. Remove os pacotes via RPM (se existirem no banco de dados)
sudo rpm -e $(rpm -qa | grep "kernel-.*zen") 2>/dev/null

# 2. Limpeza Manual (O "Anti-cp"): Remove vmlinuz, initramfs e config que sobraram
# Usamos o wildcard *zen* para garantir que tudo que o pipeline gerou seja deletado
sudo rm -fv /boot/*zen*
sudo rm -rf /lib/modules/*zen*

# 3. Atualiza o GRUB para remover as entradas mortas
echo -e "${RED}[*] Updating GRUB to remove Zen entries...${CLEAR_COLOR}"
sudo grub2-mkconfig -o /boot/grub2/grub.cfg

echo -e "${GREEN}[DONE] System configurations and Zen binaries removed.${CLEAR_COLOR}"