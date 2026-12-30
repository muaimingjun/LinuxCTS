#!/bin/bash

# ====================================================
# UU 远程官方版 Linux 一键安装
# 官网: https://uuyc.163.com/
#
# 流程: Ubuntu 18.04+ -> 直接执行官方 install.sh
#       Debian 12+    -> 兼容模式：通过官方下载接口安装官方 deb
#       (官方脚本仅允许 Ubuntu，Debian 下用同一官方 deb 包手动安装)
# 仅支持 x86_64 (amd64)
# ====================================================

set -o pipefail

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

info() { echo -e "${CYAN}$*${NC}"; }
ok()   { echo -e "${GREEN}$*${NC}"; }
warn() { echo -e "${YELLOW}$*${NC}"; }
die()  { echo -e "${RED}$*${NC}" >&2; exit 1; }

OFFICIAL_INSTALLER="https://uuyc.163.com/install.sh"
OFFICIAL_DEB_API="https://api.nrd.nie.163.com/api/v1/release/dl/8?channel=gwqd"

run_root() {
    if [ "$(id -u)" -eq 0 ]; then
        "$@"
    else
        sudo "$@"
    fi
}

[ -r /etc/os-release ] || die "无法读取 /etc/os-release"
. /etc/os-release

for c in dpkg dpkg-deb dpkg-query apt-get; do
    command -v "$c" >/dev/null 2>&1 || die "缺少命令: $c"
done

case "$(dpkg --print-architecture)" in
    amd64) ARCH=amd64 ;;
    *) die "UU 远程官方目前仅提供 amd64 (x86_64) 安装包，当前架构: $(dpkg --print-architecture)" ;;
esac

if [ "$(id -u)" -ne 0 ] && ! command -v sudo >/dev/null 2>&1; then
    die "需要 sudo（或以 root 运行）"
fi

if ! command -v curl >/dev/null 2>&1; then
    info "==> 安装 curl"
    run_root apt-get update || warn "apt-get update 失败，继续尝试安装 curl"
    run_root env DEBIAN_FRONTEND=noninteractive apt-get install -y curl || die "安装 curl 失败"
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

install_with_debian_compat() {
    local deb="$TMP/uuyc.deb"
    local pkg_name pkg_arch pkg_ver installed_status installed_ver

    warn "官方 install.sh 仅支持 Ubuntu，当前系统: ${PRETTY_NAME:-${ID:-unknown}}"
    warn "改用官方下载接口获取官方 deb 包安装（兼容用法，非官方支持范围）"

    info "==> 下载官方 UU 远程 deb"
    curl -fL --proto '=https' --proto-redir '=https' \
        --connect-timeout 15 --max-time 600 --retry 2 \
        -o "$deb" "$OFFICIAL_DEB_API" || die "下载官方 deb 失败，请检查网络"

    dpkg-deb --info "$deb" >/dev/null 2>&1 || die "下载的文件不是有效的 deb 包"
    pkg_name=$(dpkg-deb -f "$deb" Package)
    pkg_arch=$(dpkg-deb -f "$deb" Architecture)
    pkg_ver=$(dpkg-deb -f "$deb" Version)
    [ "$pkg_name" = "uuyc" ] || die "deb 包名不符: ${pkg_name}"
    [ "$pkg_arch" = "$ARCH" ] || die "deb 架构不符: ${pkg_arch}"
    ok "官方版本: uuyc ${pkg_ver}"

    installed_status=$(dpkg-query -W -f='${Status}' uuyc 2>/dev/null || true)
    installed_ver=$(dpkg-query -W -f='${Version}' uuyc 2>/dev/null || true)
    if [ "$installed_status" = "install ok installed" ]; then
        if dpkg --compare-versions "$installed_ver" gt "$pkg_ver"; then
            die "本机已安装更新的 uuyc ${installed_ver}，拒绝降级到 ${pkg_ver}"
        elif [ "$installed_ver" = "$pkg_ver" ]; then
            ok "已安装同版本 uuyc ${pkg_ver}，跳过重新安装"
            return 0
        else
            info "==> 更新 uuyc ${installed_ver} -> ${pkg_ver}"
        fi
    else
        info "==> 安装 uuyc ${pkg_ver}"
    fi

    info "==> 更新软件源 (apt-get update)"
    run_root apt-get update || warn "apt-get update 失败，继续尝试安装"

    run_root env DEBIAN_FRONTEND=noninteractive apt-get install -y "$deb" \
        || die "apt 安装 uuyc 失败（可能是缺少依赖或 Debian 版本不兼容）"

    [ "$(dpkg-query -W -f='${Status}' uuyc 2>/dev/null || true)" = "install ok installed" ] \
        || die "安装后校验失败：uuyc 未处于已安装状态"
    ok "uuyc ${pkg_ver} 安装成功"

    if [ -d /run/systemd/system ]; then
        if systemctl is-active --quiet uuyc.socket 2>/dev/null; then
            ok "uuyc.socket 服务已启动"
        else
            warn "uuyc.socket 当前未处于 active 状态，可尝试: sudo systemctl enable --now uuyc.socket"
        fi
    fi
}

is_debian_family() {
    case " ${ID:-} ${ID_LIKE:-} " in
        *" debian "*|*" ubuntu "*) return 0 ;;
    esac
    [ -r /etc/debian_version ]
}

COMPAT_MODE=0
case "${ID:-}" in
    ubuntu)
        if ! dpkg --compare-versions "${VERSION_ID:-0}" ge 18.04; then
            die "官方脚本仅支持 Ubuntu 18.04 及以上，当前: ${VERSION_ID:-unknown}"
        fi
        info "==> 检测到 Ubuntu ${VERSION_ID:-}，执行 UU 远程官方安装脚本"
        curl -fsSL --proto '=https' --proto-redir '=https' \
            --connect-timeout 15 --max-time 600 --retry 2 \
            -o "$TMP/install.sh" "$OFFICIAL_INSTALLER" || die "下载官方 install.sh 失败，请检查网络"
        if [ "$(id -u)" -eq 0 ]; then
            sh "$TMP/install.sh" || die "官方安装脚本执行失败"
        else
            sudo sh "$TMP/install.sh" || die "官方安装脚本执行失败"
        fi
        ;;
    debian)
        if ! dpkg --compare-versions "${VERSION_ID:-0}" ge 12; then
            die "Debian 兼容模式需要 Debian 12 及以上，当前: ${VERSION_ID:-unknown}"
        fi
        COMPAT_MODE=1
        install_with_debian_compat
        ;;
    *)
        if is_debian_family; then
            COMPAT_MODE=1
            install_with_debian_compat
        else
            die "仅支持 Ubuntu 18.04+ 或 Debian 12+ 及 Debian 系衍生版（x86_64），当前系统: ${ID:-unknown}"
        fi
        ;;
esac

echo
ok "================ UU 远程官方版已安装 ================"
ok " 启动方式: 应用菜单中的“网易 UU 远程”，或终端执行 uuyc（不要加 sudo）"
ok " 首次使用需要登录 UU 账号"
ok "===================================================="
echo
if [ "$COMPAT_MODE" = "1" ]; then
    warn "兼容模式未自动安装 GNOME 锁屏扩展；Wayland 锁屏后远控可手动安装 Allow Locked Remote Desktop。"
fi
warn "卸载: sudo apt remove -y uuyc"
