#!/usr/bin/env bash
# 自分の AI を traQ に置く。使い方は README.md
set -euo pipefail

DIR="${TRAP_AGENT_DIR:-$HOME/.config/trap-agent}"
IMAGE="${TRAP_AGENT_IMAGE:-ghcr.io/motoki317/noctiluca:v0.67.0}"
NAME=trap-agent
GRAFANA="${TRAP_AGENT_GRAFANA:-https://s-grafana-mcp.trap.jp/mcp}"
# 下の2つは、手元の traQ で試すとき用。ふつうは触らない
ORIGIN="${TRAQ_ORIGIN:-https://q.trap.jp}"
read -ra EXTRA <<< "${TRAP_AGENT_DOCKER_ARGS:-}"
KIT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() { echo "$*" >&2; exit 1; }

in_box() {
  docker run --rm "${EXTRA[@]}" --user "$(id -u):$(id -g)" -e HOME=/home/noctiluca \
    -v "$DIR:/home/noctiluca" --env-file "$DIR/environment" "$@"
}

plan() { sed -n 's/^  type: \(claude\|codex\)$/\1/p' "$DIR/config.yaml"; }

# environment の1行を入れ替える
put_env() {
  sed -i "/^$1=/d" "$DIR/environment"
  printf '%s=%s\n' "$1" "$2" >> "$DIR/environment"
}

init() {
  [[ -e "$DIR/config.yaml" ]] && { echo "設定はもうあります: $DIR（やり直すなら、このフォルダーを別名にしてください）"; return; }
  local id plan token uuid
  read -rp "traP ID（@ なし）: " id
  [[ "$id" =~ ^[A-Za-z0-9_-]+$ ]] || die "traP ID の形が違います"
  read -rp "使うプラン（claude / codex）: " plan
  [[ "$plan" == claude || "$plan" == codex ]] || die "claude か codex と入れてください（ChatGPT のプランなら codex）"
  read -rsp "Bot のアクセストークン（画面には出ません）: " token; echo
  # トークンは標準入力で渡す（コマンドの一覧に出さないため）
  uuid="$(printf 'header = "Authorization: Bearer %s"\n' "$token" \
    | curl -fsS --config - "$ORIGIN/api/v3/users?name=$id" \
    | grep -oE '"id":"[0-9a-f-]{36}"' | head -n1 | cut -d'"' -f4)" || true
  [[ -n "$uuid" ]] || die "traQ で $id を確かめられませんでした。ID とトークンを見直してください"

  mkdir -p "$DIR"; chmod 700 "$DIR"
  (umask 077; printf '%s' "$token" > "$DIR/traq-bot-token"; echo "TZ=Asia/Tokyo" > "$DIR/environment")
  # 自分の Gmail や Drive のコネクターを Bot に持ち込まない（Claude は mcp.json に書いた物だけ、Codex は apps を切る）
  local command=""
  if [[ "$plan" == claude ]]; then
    echo '{"mcpServers":{}}' > "$DIR/mcp.json"
    command=$'\n  command: [claude, --strict-mcp-config, --mcp-config, /home/noctiluca/mcp.json]'
  else
    mkdir -p "$DIR/.codex"; printf '[features]\napps = false\n' > "$DIR/.codex/config.toml"
  fi
  cat > "$DIR/config.yaml" <<YAML
messaging:
  - name: traq
    type: traq
    owner: $uuid  # @$id
    traq:
      origin: $ORIGIN
      access_token:
        file: traq-bot-token
    trust: {}  # 自分の呼びかけだけで動く。消すと、だれの呼びかけでも自分のプランが使われる
    require_mention: true
model:
  type: $plan$command
heartbeat:
  enabled: false  # 呼ばれていない間はプランを使わない
rest:
  cron: "0 4 * * *"
  tz: Asia/Tokyo
YAML
  echo "設定を作りました: $DIR"
}

logged_in() {
  if [[ "$(plan)" == codex ]]; then in_box "$IMAGE" codex login status; else in_box "$IMAGE" claude auth status; fi >/dev/null 2>&1
}

login() {
  echo "AI の道具を入れます（1〜2分）"
  if [[ "$(plan)" == codex ]]; then
    in_box "$IMAGE" bash -c 'command -v codex || curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh' >/dev/null 2>&1 || true
    in_box "$IMAGE" codex --version >/dev/null 2>&1 || die "入れられませんでした。ネットにつながっているかを見て、./setup.sh login をもう一度"
    in_box -it "$IMAGE" codex login --device-auth
  else
    in_box "$IMAGE" bash -c 'command -v claude || curl -fsSL https://claude.ai/install.sh | bash' >/dev/null 2>&1 || true
    in_box "$IMAGE" claude --version >/dev/null 2>&1 || die "入れられませんでした。ネットにつながっているかを見て、./setup.sh login をもう一度"
    in_box -it "$IMAGE" claude setup-token
    local t; read -rsp "上に出たトークンを貼る（画面には出ません）: " t; echo
    put_env CLAUDE_CODE_OAUTH_TOKEN "$t"
  fi
}

# Wiki と CodiMD も調べられるようにする（traQ だけなら要らない）
search() {
  grep -q '^mcp_servers:' "$DIR/config.yaml" || cat >> "$DIR/config.yaml" <<'YAML'
mcp_servers:
  - name: trap-search
    url: https://search.trap.show/mcp
    scopes: [openid]
YAML
  in_box -it "$IMAGE" noctiluca mcp-login trap-search
  start
}

# Grafana のメトリクス・ログ・アラートを読めるようにする（読むだけ。書く操作は向こう側で切ってある）
grafana() {
  local user pass
  read -rp "Grafana MCP のユーザー名: " user
  read -rsp "パスワード（画面には出ません）: " pass; echo
  put_env GRAFANA_TRAP_AUTH "Basic $(printf '%s:%s' "$user" "$pass" | base64 -w0)"
  if [[ "$(plan)" == codex ]]; then
    grep -q '^\[mcp_servers.grafana-trap\]' "$DIR/.codex/config.toml" || cat >> "$DIR/.codex/config.toml" <<TOML

[mcp_servers.grafana-trap]
url = "$GRAFANA"
env_http_headers = { Authorization = "GRAFANA_TRAP_AUTH" }
TOML
  else
    # ${GRAFANA_TRAP_AUTH} は、このまま書いておき、動くときに environment から読む
    cat > "$DIR/mcp.json" <<JSON
{"mcpServers":{"grafana-trap":{"type":"http","url":"$GRAFANA","headers":{"Authorization":"\${GRAFANA_TRAP_AUTH}"}}}}
JSON
  fi
  start
}

# 開発も頼めるようにする。渡した GitHub の権限は、AI もそのまま使える
github() {
  local v=2.108.0 arch=amd64
  [[ "$(uname -m)" =~ ^(aarch64|arm64)$ ]] && arch=arm64
  in_box "$IMAGE" bash -c "mkdir -p ~/.local/bin && curl -fsSL https://github.com/cli/cli/releases/download/v$v/gh_${v}_linux_$arch.tar.gz | tar -xz -C ~/.local/bin --strip-components=2 gh_${v}_linux_$arch/bin/gh"
  in_box -it "$IMAGE" gh auth login --hostname github.com --git-protocol https --web
}

start() {
  mkdir -p "$DIR/memory/owner/trap"
  cp "$KIT"/agent/*.md "$DIR/memory/owner/trap/"
  in_box "$IMAGE" noctiluca check-config
  logged_in || die "まだ AI にログインしていません。./setup.sh login を先に"
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker run -d --name "$NAME" --restart unless-stopped "${EXTRA[@]}" \
    --user "$(id -u):$(id -g)" -e HOME=/home/noctiluca \
    -v "$DIR:/home/noctiluca" --env-file "$DIR/environment" "$IMAGE" >/dev/null
  echo "動きました。traQ で自分の Bot に「自己紹介して」と DM してください"
}

main() {
  command -v docker >/dev/null || die "Docker が見つかりません。README の「用意する物」を見てください"
  [[ "$1" == all || "$1" == init || -e "$DIR/config.yaml" ]] || die "まだ設定がありません。先に ./setup.sh だけで動かしてください"
  case "$1" in
    all) init; login; start ;;
    init|login|start|search|grafana|github) "$1" ;;
    update) git -C "$KIT" pull --ff-only; exec "$KIT/setup.sh" start ;;
    stop) docker stop "$NAME" ;;
    log) docker logs -f --tail 100 "$NAME" ;;
    *) die "使い方: ./setup.sh [login|start|stop|log|update|search|grafana|github]" ;;
  esac
}
main "${1:-all}"
