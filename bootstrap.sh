#!/bin/bash
# ===== BOOTSTRAP SCRIPT =====
# まだリポジトリが無いマシン向けの入口
#   1. Homebrew のインストール (macOS．Command Line Tools も同時に入る)
#   2. git, gh のインストール (macOS: Homebrew, Ubuntu/Debian: apt)
#   3. gh の認証 ($GH_TOKEN があればそれを保存，無ければ対話ログイン) と git への認証設定
#   4. dotfiles を clone (済みなら pull) して install.sh を実行
#
# 使い方 (private リポジトリのため API 経由でトークン付き取得):
#   read -rs GH_TOKEN && export GH_TOKEN
#   curl -fsSL -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github.raw" \
#     https://api.github.com/repos/arumino-om/dotfiles/contents/bootstrap.sh | bash
# ============================

# パイプ実行で途中までしか受信できなかった場合に中途半端に動かないよう，
# 全体を関数に包んで最後に呼び出す

REPO="arumino-om/dotfiles"

# curl | bash だと標準入力がパイプなので，対話が必要なコマンドは端末から入力させる
run_tty() {
    if [ ! -t 0 ] && { true </dev/tty; } 2>/dev/null; then
        "$@" </dev/tty
    else
        "$@"
    fi
}

ensure_homebrew() {
    local brew_bin
    for brew_bin in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        if [ -x "$brew_bin" ]; then
            eval "$("$brew_bin" shellenv)"
            return 0
        fi
    done

    echo "install: Homebrew"
    run_tty /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
    ensure_homebrew
}

# root ならそのまま，そうでなければ sudo を付けて実行する
# (sudo のパスワードは sudo 自身が端末から読むので run_tty は不要)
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

# curl | bash の残りを読み込まないよう標準入力を塞いで apt-get を実行する
apt_get() {
    as_root env DEBIAN_FRONTEND=noninteractive apt-get "$@" </dev/null
}

# gh 公式の apt リポジトリを登録する (https://github.com/cli/cli/blob/trunk/docs/install_linux.md)
# 失敗したら 1 を返す (呼び出し側でディストリ標準の gh にフォールバック)
add_gh_apt_repo() {
    local keyring=/etc/apt/keyrings/githubcli-archive-keyring.gpg
    local list=/etc/apt/sources.list.d/github-cli.list
    [ -f "$list" ] && return 0

    echo "apt:    gh のリポジトリを追加"
    local tmp
    tmp="$(mktemp)"
    if ! curl -fsSL -o "$tmp" https://cli.github.com/packages/githubcli-archive-keyring.gpg; then
        rm -f "$tmp"
        return 1
    fi
    as_root mkdir -p -m 755 /etc/apt/keyrings /etc/apt/sources.list.d
    as_root install -m 644 "$tmp" "$keyring"
    echo "deb [arch=$(dpkg --print-architecture) signed-by=$keyring] https://cli.github.com/packages stable main" >"$tmp"
    as_root install -m 644 "$tmp" "$list"
    rm -f "$tmp"
}

# Ubuntu/Debian: git, gh を apt でインストール
ensure_apt_tools() {
    local missing=()
    command -v git >/dev/null 2>&1 || missing+=(git)
    command -v gh >/dev/null 2>&1 || missing+=(gh)
    [ ${#missing[@]} -eq 0 ] && return 0

    if [[ " ${missing[*]} " == *" gh "* ]]; then
        # リポジトリ登録に必要なもの
        command -v curl >/dev/null 2>&1 && [ -d /etc/ssl/certs ] || {
            apt_get update
            apt_get install -y ca-certificates curl
        }
        add_gh_apt_repo ||
            echo "warn:   gh のリポジトリを追加できませんでした．ディストリ標準の gh を使います" >&2
    fi

    echo "apt:    ${missing[*]}"
    apt_get update
    apt_get install -y "${missing[@]}"
}

ensure_tools() {
    if [ "$(uname)" = "Darwin" ]; then
        ensure_homebrew
        local pkg
        for pkg in git gh; do
            brew list --formula "$pkg" >/dev/null 2>&1 || brew install "$pkg"
        done
    elif command -v apt-get >/dev/null 2>&1; then
        ensure_apt_tools
    fi

    local cmd
    for cmd in git gh; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            echo "$cmd が見つかりません．インストールしてから再実行してください" >&2
            exit 1
        fi
    done
}

# gh の認証情報を保存し，git の認証にも gh を使わせる
# (GH_TOKEN が環境変数にあると gh auth login は保存を拒否するため外して実行)
ensure_gh_auth() {
    if env -u GH_TOKEN gh auth status >/dev/null 2>&1; then
        echo "auth:   gh はログイン済み"
    elif [ -n "${GH_TOKEN:-}" ]; then
        echo "auth:   GH_TOKEN で gh にログイン"
        printf '%s\n' "$GH_TOKEN" | env -u GH_TOKEN gh auth login --hostname github.com --with-token
    else
        echo "auth:   gh に対話ログイン"
        run_tty env -u GH_TOKEN gh auth login --hostname github.com --git-protocol https --web
    fi

    env -u GH_TOKEN gh auth setup-git --hostname github.com
}

main() {
    set -euo pipefail

    local dest="${DOTFILES_DIR:-$HOME/ghq/github.com/$REPO}" # ghq の配置に合わせる

    ensure_tools
    ensure_gh_auth

    if [ -d "$dest/.git" ]; then
        echo "pull:   $dest"
        git -C "$dest" pull --ff-only
    else
        echo "clone:  $REPO -> $dest"
        mkdir -p "$(dirname "$dest")"
        git clone "https://github.com/$REPO.git" "$dest"
    fi

    # 認証は保存済みなので以降の処理にトークンを引き継がない
    unset GH_TOKEN
    run_tty "$dest/install.sh"
}

main "$@"
