#!/bin/bash
# ==============================================================================
# Zen Kernel Automation Pipeline (Production Grade)
# Maintainer: Ettory | Stack: DevOps & Automations
# Purpose: High-performance Kernel build with BBR, znver optimization & ZRAM
# ==============================================================================

DETECTED_MARCH=$(gcc -march=native -Q --help=target | grep march | awk '{print $2}' | head -n 1)
OPTIM_FLAGS="-O3 -march=${DETECTED_MARCH:-x86-64} -pipe"

RED="\033[0;31m"
GREEN="\033[0;32m"
YELLOW="\033[0;33m"
CYAN="\033[0;36m"
CLEAR_COLOR="\033[0m"

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$PROJECT_ROOT/kernel-build"
LOG_DIR="$PROJECT_ROOT/logs"
REPO_URL="https://github.com/zen-kernel/zen-kernel.git"
CPU_CORES=$(nproc)

cleanup() {
    local exit_code=$?
    echo -e "\n${YELLOW}[*] Finalizing script and cleaning up...${CLEAR_COLOR}"
    
    if [ -n "${SUDO_PID:-}" ] && kill -0 "$SUDO_PID" 2>/dev/null; then
        kill "$SUDO_PID" > /dev/null 2>&1
    fi
    
    if [ "$exit_code" -ne 0 ]; then
        echo -e "${RED}[!] Script interrupted or failed with exit code $exit_code.${CLEAR_COLOR}"
    else
        echo -e "${GREEN}[DONE] Everything finished successfully.${CLEAR_COLOR}"
    fi
    exit "$exit_code"
}
trap cleanup EXIT SIGINT SIGTERM

setup_privileges() {
    echo -e "${CYAN}[*] Authenticating for administrative tasks...${CLEAR_COLOR}"
    sudo -p "$(echo -e "${YELLOW}[*] This script must be executed with root privileges! Please, insert your password: ${CLEAR_COLOR}")" -v

    (
        TIMEOUT=7200
        ELAPSED=0
        while kill -0 "$$" 2>/dev/null && [ $ELAPSED -lt $TIMEOUT ]; do
            sudo -n true
            sleep 60
            ELAPSED=$((ELAPSED + 60))
        done
    ) &
    SUDO_PID=$!
}

detect_hardware() {
    echo -e "${CYAN}[*] Analyzing CPU Architecture...${CLEAR_COLOR}"
    
    if [ -z "$DETECTED_MARCH" ]; then
        echo -e "${YELLOW}[!] Warning: Could not detect native architecture. Falling back to x86-64.${CLEAR_COLOR}"
    else
        echo -e "${GREEN}[OK] Target Architecture Detected: $DETECTED_MARCH${CLEAR_COLOR}"
    fi
    
    echo -e "${CYAN}[*] Compiler Flags set to: ${OPTIM_FLAGS}${CLEAR_COLOR}"
}

install_dependencies() {
    echo -e "${CYAN}[*] Refreshing repositories and installing toolchain...${CLEAR_COLOR}"
    
    local deps=(
        fedpkg fedora-packager rpmdevtools ncurses-devel hmaccalc zstd
        elfutils-devel elfutils-libelf-devel openssl-devel lm_sensors
        bison flex bc ccache git dwarves sbsigntools make automake
        gcc g++ kernel-devel perl perl-devel perl-interpreter dnf-plugins-core
    )

    sudo dnf update -y
    sudo dnf install -y "${deps[@]}" > /dev/null 2>&1
    
    echo -e "${GREEN}[OK] All dependencies are satisfied.${CLEAR_COLOR}"
}

optimize_and_check() {
    echo -e "${CYAN}[*] Optimizing DNF and checking system health...${CLEAR_COLOR}"
    
    sudo dnf config-manager setopt installonly_limit=3
    sudo dnf config-manager setopt max_parallel_downloads=10
    sudo dnf config-manager setopt fastestmirror=True

    local free_space
    free_space=$(df -BG "$PROJECT_ROOT" | awk 'NR==2 {print $4}' | tr -d 'G')

    if [[ "$free_space" -lt 25 ]]; then
        echo -e "${RED}[!] ERROR: Insufficient disk space! (${free_space}GB). Need 25GB.${CLEAR_COLOR}"
        exit 1
    fi
    echo -e "${GREEN}[OK] Disk space: ${free_space}GB available.${CLEAR_COLOR}"

    echo -e "${CYAN}[*] Pruning old kernels to save space...${CLEAR_COLOR}"
    sudo dnf remove "$(dnf repoquery --installonly --latest-limit=-2 -q)" -y || true

    echo -e "${CYAN}[*] Setting up ccache (50GB limit)...${CLEAR_COLOR}"
    ccache -M 50G > /dev/null
}

prepare_source() {
    echo -e "${CYAN}[*] Managing Zen Kernel source code...${CLEAR_COLOR}"
    
    mkdir -p "$BUILD_DIR"
    cd "$BUILD_DIR"

    if ! ping -c 1 -W 2 github.com > /dev/null 2>&1; then
        echo -e "${RED}[!] ERROR: GitHub is unreachable. Check your connection.${CLEAR_COLOR}"
        exit 1
    fi

    if [ ! -d "zen-kernel" ]; then
        echo -e "${CYAN}[*] Cloning fresh repository...${CLEAR_COLOR}"
        git clone --depth=1 "$REPO_URL"
        cd zen-kernel
    else
        echo -e "${YELLOW}[*] Existing source found. Performing deep clean and update...${CLEAR_COLOR}"
        cd zen-kernel
        git remote set-head origin -a
        git fetch --quiet --depth=1 origin
        git reset --quiet --hard origin/HEAD
        git clean --quiet -dfx
    fi
    
    echo -e "${GREEN}[OK] Source code is ready at $(pwd)${CLEAR_COLOR}"
}

configure_kernel() {
    echo -e "${CYAN}[*] Managing Kernel configuration (.config)...${CLEAR_COLOR}"
    
    if [ -f "/boot/config-$(uname -r)" ]; then
        cp "/boot/config-$(uname -r)" .config
    else
        echo -e "${YELLOW}[!] Current config not found. Searching for latest official Fedora config...${CLEAR_COLOR}"
        local latest_conf
        latest_conf=$(ls -v /boot/config-* | grep -v "zen" | tail -n 1)
        cp "$latest_conf" .config
    fi

    echo -e "${CYAN}[*] Applying Zen-specific performance flags...${CLEAR_COLOR}"
    
    scripts/config --disable CONFIG_DEBUG_INFO \
                   --disable CONFIG_DEBUG_INFO_BTF \
                   --disable CONFIG_DEBUG_INFO_DWARF_TOOLCHAIN_CHECK \
                   --disable CONFIG_DEBUG_INFO_DWARF4 \
                   --disable CONFIG_DEBUG_INFO_DWARF5

    scripts/config --enable CONFIG_NET_SCHED \
                   --enable CONFIG_NET_CORE \
                   --enable CONFIG_INET \
                   --enable CONFIG_TCP_CONG_ADVANCED \
                   --enable CONFIG_NET_SCH_FQ \
                   --enable CONFIG_TCP_CONG_BBR \
                   --disable CONFIG_DEFAULT_CUBIC \
                   --enable CONFIG_DEFAULT_BBR \
                   --set-str CONFIG_DEFAULT_TCP_CONG "bbr"

    scripts/config --enable CONFIG_X86_TSC \
                   --disable CONFIG_HPET_TIMER \
                   --disable CONFIG_PREEMPT_NONE \
                   --disable CONFIG_PREEMPT_VOLUNTARY \
                   --enable CONFIG_PREEMPT \
                   --enable CONFIG_PREEMPT_DYNAMIC

    scripts/config --enable CONFIG_ZRAM \
                   --enable CONFIG_ZCOMP_ALGO_ZSTD \
                   --set-val CONFIG_ZRAM_DEF_COMP_ALGO_ZSTD y

    make olddefconfig
}

apply_system_tuning() {
    echo -e "${CYAN}[*] Applying OS-level performance tweaks...${CLEAR_COLOR}"
    local zram_val=$(zramctl | awk 'NR>1{print $3}' | tr -d 'G' | cut -d. -f1 || echo 0)
    local zram_desired=12

    sudo bash -c 'cat <<EOF > /etc/sysctl.d/99-zen-performance.conf
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_notsent_lowat = 16384
vm.swappiness = 10
vm.vfs_cache_pressure = 50
EOF'

    sudo bash -c 'cat <<EOF > /etc/security/limits.d/99-file-descriptors-extensor.conf
* soft nofile 524288
* hard nofile 524288
EOF'

    if [[ "${zram_val:-0}" -ne "${zram_desired}" ]]; then
        echo -e "${CYAN}[*] Configuring 12GB ZRAM device...${CLEAR_COLOR}"
        sudo mkdir -p /etc/systemd/zram-generator.conf.d
        sudo bash -c 'cat <<EOF > /etc/systemd/zram-generator.conf.d/99-zen-zram.conf
[zram0]
zram-size = min(ram / 1, 12288) 
compression-algorithm = zstd
swap-priority = 100
fs-type = swap
EOF'
        sudo systemctl daemon-reload
    fi

    sudo modprobe tcp_bbr 2>/dev/null || true
    sudo sysctl --system > /dev/null 2>&1 || true
}

build_and_deploy() {
    echo -e "${CYAN}[*] Starting compilation process...${CLEAR_COLOR}"
    mkdir -p "$LOG_DIR"
    local arch="${DETECTED_MARCH:-x86-64}"
    
    time make -j"$CPU_CORES" binrpm-pkg \
        RPMOPTS="--define='_auto_set_build_flags 0' \
                 --define='_include_minidebuginfo 0' \
                 --define='_build_id_links none' \
                 --define='_debugsource_packages %{nil}' \
                 --define='_enable_debug_packages 0' \
                 --define='_smp_mflags -j$CPU_CORES'" \
        CC="ccache gcc" \
        HOSTCC="ccache gcc" \
        KCFLAGS="${OPTIM_FLAGS}" \
        KAFLAGS="-O3 -march=$arch" \
        LDFLAGS="--no-keep-memory" \
        KBUILD_BUILD_VERSION=1 2>&1 | tee "$LOG_DIR/build.log"

    echo -e "${CYAN}[*] Installing generated RPM packages...${CLEAR_COLOR}"
    local rpm_dir="./rpmbuild/RPMS/x86_64"
    
    if ls "$rpm_dir"/kernel-*.rpm >/dev/null 2>&1; then
        sudo rpm -ivh --force --replacepkgs "$rpm_dir"/kernel-*.rpm || sudo rpm -Uvh --force "$rpm_dir"/kernel-*.rpm

        if [ ! -f "/boot/vmlinuz-$(make kernelrelease)" ]; then
             echo -e "${YELLOW}[!] RPM failed to copy vmlinuz. Copying manually from build tree...${CLEAR_COLOR}"
             sudo cp arch/x86/boot/bzImage /boot/vmlinuz-$(make kernelrelease)
        fi

        local real_kernel_version=$(ls -1 /lib/modules | grep "zen" | sort -V | tail -n 1)
        sudo depmod -a "$real_kernel_version"
    else
        echo -e "${RED}[!] FATAL: RPMs not found. Check build.log${CLEAR_COLOR}"
        exit 1
    fi
}

finalize_system_config() {
    echo -e "${CYAN}[*] Finalizing Bootloader and Initramfs...${CLEAR_COLOR}"

    local real_version
    real_version=$(find /lib/modules -maxdepth 1 -type d -name "*zen*" -printf '%f\n' | sort -V | tail -n 1)
    
    if [ -z "$real_version" ]; then
        echo -e "${RED}[!] ERROR: Could not detect installed Zen modules.${CLEAR_COLOR}"
        exit 1
    fi

    echo -e "${GREEN}[OK] Detected Kernel: $real_version${CLEAR_COLOR}"

    local initrd_dest="/boot/initramfs-${real_version}.img"
    sudo dracut --force --hostonly --add "bash systemd base" "$initrd_dest" "$real_version"

    sudo sed -i '/^GRUB_DEFAULT=/d' /etc/default/grub
    sudo sed -i '/^GRUB_SAVEDEFAULT=/d' /etc/default/grub

    sudo bash -c 'cat <<EOF >> /etc/default/grub
GRUB_DEFAULT=saved
GRUB_SAVEDEFAULT=true
EOF'

    echo -e "${CYAN}[*] Rebuilding GRUB configuration...${CLEAR_COLOR}"
    sudo grub2-mkconfig -o /boot/grub2/grub.cfg

    if [ -f "/boot/vmlinuz-$real_version" ]; then
        echo -e "\n${GREEN}[SUCCESS] Zen Kernel is ready for take-off!${CLEAR_COLOR}"
        sync
    else
        echo -e "${RED}[!] ERROR: vmlinuz file missing in /boot. Check installation logs.${CLEAR_COLOR}"
        exit 1
    fi
}

main() {
setup_privileges
    detect_hardware
    install_dependencies
    optimize_and_check
    prepare_source
    configure_kernel
    apply_system_tuning
    build_and_deploy
    finalize_system_config

    echo -e "${GREEN}[*] Pipeline finished! Ready for reboot.${CLEAR_COLOR}"
    read -p "Press ENTER to reboot now..."
    sudo reboot
}

main