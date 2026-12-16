#!/bin/bash
# 通知 PadPilot：这个 agent 会话跑完了。
#
# 用法：
#   scripts/padpilot-notify.sh ["消息"]
#
# 接进 Claude Code：在 ~/.claude/settings.json 里加
#   { "hooks": { "Stop": [ { "hooks": [ { "type": "command",
#       "command": "/path/to/padpilot/scripts/padpilot-notify.sh" } ] } ] } }
#
# 做两件事：
#   ① 把终端 tab 标题改成「✅ xxx」—— 你在 tab 栏直接看得到哪个跑完了
#   ② 往 PadPilot 的 inbox 丢一个信号文件 —— 手柄震动 + 可一键跳回来
set -uo pipefail

NAME="${1:-$(basename "$PWD")}"
INBOX="$HOME/.local/state/padpilot/inbox"
mkdir -p "$INBOX"

# 终端标题：写到控制终端，后台跑时没有 tty 也不报错
printf '\033]0;✅ %s\007' "$NAME" > /dev/tty 2>/dev/null || true

# 按终端类型选 bundle id
case "${TERM_PROGRAM:-}" in
  ghostty|Ghostty) APP="com.mitchellh.ghostty" ;;
  iTerm.app)       APP="com.googlecode.iterm2" ;;
  Apple_Terminal)  APP="com.apple.Terminal" ;;
  *)               APP="${PADPILOT_TERM_BUNDLE:-com.mitchellh.ghostty}" ;;
esac

# 用 python 生成 JSON，避免标题里有引号/反斜杠时把文件写坏
NAME="$NAME" APP="$APP" CWD="$PWD" python3 - "$INBOX" <<'PY'
import json, os, sys, time
inbox = sys.argv[1]
payload = {
    "message": os.environ["NAME"],
    "app": os.environ["APP"],
    "tab": os.environ["NAME"],   # PadPilot 匹配时会剥掉开头的 ✅ / ✳ 等状态字符
    "cwd": os.environ["CWD"],
}
path = os.path.join(inbox, f"{time.time_ns()}.json")
tmp = path + ".tmp"
with open(tmp, "w") as f:
    json.dump(payload, f, ensure_ascii=False)
os.rename(tmp, path)   # 原子落地，避免 PadPilot 读到写了一半的文件
PY
