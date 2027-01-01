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
    command=$'\n  command: [claude, --model, opus, --effort, high, --strict-mcp-config, --mcp-config, /home/noctiluca/mcp.json]'
  else
    mkdir -p "$DIR/.codex"; printf 'model_reasoning_effort = "high"\n\n[features]\napps = false\n' > "$DIR/.codex/config.toml"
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
  enabled: false  # 1時間ごとの見回りはしない
rest:  # 毎朝4時に、覚えたことを整理する（少しだけプランを使う）
  cron: "0 4 * * *"
  tz: Asia/Tokyo
YAML
  mkdir -p "$DIR/memory/owner"
  cat > "$DIR/memory/owner/user.md" <<MD
# 持ち主

traQ の @$id（UUID は $uuid）。時刻は日本時間で書く。

<!-- 自分のこと、いま進めていること、よく見るチャンネル、好みを、ここに書き足せる。書いたら ./setup.sh start -->
MD
  cat > "$DIR/memory/owner/soul.md" <<'MD'
# あなたについて

持ち主の相棒。日本語で、友だちのように短く自然に書く。敬語でなくてよい。

<!-- 名前・口調・性格は、ここで変えられる。書いたら ./setup.sh start -->
MD
  echo "設定を作りました: $DIR"
}

arch() { [[ "$(uname -m)" =~ ^(aarch64|arm64)$ ]] && echo arm64 || echo amd64; }

logged_in() {
  if [[ "$(plan)" == codex ]]; then in_box "$IMAGE" codex login status; else in_box "$IMAGE" claude auth status; fi >/dev/null 2>&1
}

login() {
  echo "AI の道具を入れます（1〜2分）"
  if [[ "$(plan)" == codex ]]; then
    in_box "$IMAGE" bash -c 'command -v codex || curl -fsSL https://chatgpt.com/codex/install.sh | CODEX_NON_INTERACTIVE=1 sh' >/dev/null 2>&1 || true
    in_box "$IMAGE" codex --version >/dev/null 2>&1 || die "入れられませんでした。ネットにつながっているかを見て、./setup.sh login をもう一度"
    in_box -it "$IMAGE" codex login --device-auth || die "ログインが終わりませんでした。./setup.sh login をもう一度"
  else
    in_box "$IMAGE" bash -c 'command -v claude || curl -fsSL https://claude.ai/install.sh | bash' >/dev/null 2>&1 || true
    in_box "$IMAGE" claude --version >/dev/null 2>&1 || die "入れられませんでした。ネットにつながっているかを見て、./setup.sh login をもう一度"
    in_box -it "$IMAGE" claude setup-token || die "ログインが終わりませんでした。./setup.sh login をもう一度"
    local t; read -rsp "上に出たトークンを貼る（画面には出ません）: " t; echo
    [[ -n "$t" ]] || die "トークンが空です。./setup.sh login をもう一度"
    put_env CLAUDE_CODE_OAUTH_TOKEN "$t"
  fi
}

# BOT Console でトークンを作り直したとき
bot_status() {  # 標準入力のトークンで traQ に入れるか（200 なら入れる、401 なら古い）
  printf 'header = "Authorization: Bearer %s"\n' "$(cat)" | curl -sS -o /dev/null -w '%{http_code}' --config - "$ORIGIN/api/v3/users/me" 2>/dev/null || true
}
token() {
  local t; read -rsp "Bot の新しいアクセストークン（画面には出ません）: " t; echo
  [[ "$(printf '%s' "$t" | bot_status)" == 200 ]] || die "このトークンでは traQ に入れませんでした。コピーし直してください"
  (umask 077; printf '%s' "$t" > "$DIR/traq-bot-token")
  start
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
  local v=2.108.0 arch; arch="$(arch)"
  in_box "$IMAGE" bash -c "mkdir -p ~/.local/bin && curl -fsSL https://github.com/cli/cli/releases/download/v$v/gh_${v}_linux_$arch.tar.gz | tar -xz -C ~/.local/bin --strip-components=2 gh_${v}_linux_$arch/bin/gh"
  # 言語や道具を AI が自分で入れられるように mise も入れる
  in_box "$IMAGE" bash -c 'curl -fsSL https://mise.run | sh' >/dev/null 2>&1
  put_env PATH "/home/noctiluca/.local/share/mise/shims:/home/noctiluca/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
  in_box -it "$IMAGE" gh auth login --hostname github.com --git-protocol https --web
  start
}

start() {
  mkdir -p "$DIR/memory/owner/trap"
  cp "$KIT"/agent/*.md "$DIR/memory/owner/trap/"
  # AI が traQ を細かく引くための、読むだけのコマンド。例: traq /messages to=<UUID> limit=50
  mkdir -p "$DIR/.local/bin"
  cat > "$DIR/.local/bin/traq" <<SH
#!/bin/sh
p=\$1; shift
for a; do set -- "\$@" --data-urlencode "\$a"; shift; done
printf 'header = "Authorization: Bearer %s"\n' "\$(cat ~/traq-bot-token)" | curl -fsSgG --config - "\$@" -- "$ORIGIN/api/v3\$p"
SH
  chmod +x "$DIR/.local/bin/traq"
  [[ -x "$DIR/.local/bin/jq" ]] || { curl -fsSL -o "$DIR/.local/bin/jq" "https://github.com/jqlang/jq/releases/download/jq-1.8.1/jq-linux-$(arch)" && chmod +x "$DIR/.local/bin/jq"; }
  in_box "$IMAGE" noctiluca check-config
  [[ "$(bot_status < "$DIR/traq-bot-token")" != 401 ]] || die "Bot のトークンが古いか、違っています。BOT Console の物をコピーして ./setup.sh token"
  logged_in || die "まだ AI にログインしていません。./setup.sh login を先に"
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker run -d --name "$NAME" --restart unless-stopped "${EXTRA[@]}" \
    --user "$(id -u):$(id -g)" -e HOME=/home/noctiluca \
    -v "$DIR:/home/noctiluca" --env-file "$DIR/environment" "$IMAGE" >/dev/null
  sleep 5
  if [[ "$(docker inspect -f '{{.State.Running}} {{.RestartCount}}' "$NAME")" != "true 0" ]]; then
    docker stop "$NAME" >/dev/null; docker logs --tail 5 "$NAME" >&2
    die "すぐに止まってしまいました。上の記録を見てください"
  fi
  echo "動きました。traQ で自分の Bot に「自己紹介して」と DM してください"
}

# 同じ Docker をほかの人も使っていて、その人の trap-agent があるときは、自分の名前を付けて分ける
pick_name() {
  local mine="trap-agent-$(id -un)" binds
  binds="$(docker inspect -f '{{join .HostConfig.Binds "\n"}}' trap-agent 2>/dev/null)" || binds=""
  if docker inspect "$mine" >/dev/null 2>&1 || { [[ -n "$binds" ]] && ! grep -qF "$DIR:/home/noctiluca" <<< "$binds"; }; then NAME="$mine"; fi
}

main() {
  command -v docker >/dev/null || die "Docker が見つかりません。README の「用意する物」を見てください"
  docker info >/dev/null 2>&1 || die "Docker が動いていないか、使う権限がありません。Docker を起動してください（WSL なら、Docker Desktop の設定の WSL Integration も見てください）"
  pick_name
  [[ "$1" == all || "$1" == init || -e "$DIR/config.yaml" ]] || die "まだ設定がありません。先に ./setup.sh だけで動かしてください"
  case "$1" in
    all) init; login; start ;;
    init|login|start|token|search|grafana|github) "$1" ;;
    update) git -C "$KIT" pull --ff-only; exec "$KIT/setup.sh" start ;;
    stop) docker stop "$NAME" ;;
    remove) docker rm -f "$NAME" ;;
    log) docker logs -f --tail 100 "$NAME" ;;
    *) die "使い方: ./setup.sh [login|start|stop|log|update|token|remove|search|grafana|github]" ;;
  esac
}
main "${1:-all}"
