#!/bin/bash
# ===== LINUX SETUP SCRIPT =====
# install.sh から呼ばれる Linux 専用の処理
#   - apt が使えるディストリビューション (Ubuntu/Debian) なら
#     packages-linux/apt-packages.txt に記載のパッケージを apt でインストール
# git clone やリンクは install.sh 側で OS 共通に行う
# ================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# 処理対象のルート (後ろほど優先)
ROOTS=("$SCRIPT_DIR" "$SCRIPT_DIR/external")

# root ならそのまま，そうでなければ sudo を付けて実行する
as_root() {
    if [ "$(id -u)" -eq 0 ]; then
        "$@"
    elif command -v sudo >/dev/null 2>&1; then
        sudo "$@"
    else
        echo "sudo が見つかりません．root で実行するか sudo を導入してください" >&2
        exit 1
    fi
}

# $1: パッケージ一覧のパス (1行1パッケージ，# 以降はコメント)
# 未インストールのものだけ集めてまとめて apt-get install する
install_apt_packages() {
    local list="$1" line pkg
    [ -f "$list" ] || return 0

    local missing=()
    while IFS= read -r line || [ -n "$line" ]; do
        line="${line%%#*}"
        for pkg in $line; do
            dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q 'install ok installed' ||
                missing+=("$pkg")
        done
    done <"$list"

    if [ ${#missing[@]} -eq 0 ]; then
        echo "apt:    $list (インストール済み)"
        return 0
    fi

    echo "apt:    ${missing[*]}"
    as_root env DEBIAN_FRONTEND=noninteractive apt-get update </dev/null
    as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}" </dev/null
}

if ! command -v apt-get >/dev/null 2>&1; then
    echo "info:   apt-get が見つからないためパッケージのインストールをスキップします"
    exit 0
fi

for root in "${ROOTS[@]}"; do
    install_apt_packages "$root/packages-linux/apt-packages.txt"
done
