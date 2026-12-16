import Foundation

public enum DefaultConfig {
    public static let yaml = """
# PadPilot 配置 —— 改完保存即生效，不用重启
#
# 每个按键都能独立绑三种手势，互不影响：
#   tap        短按
#   hold       长按（满 holdMs 的瞬间就触发，手上马上有反馈）
#   doubleTap  双击（只有绑了它的键才会为等第二下而延迟单击）
#
# 可用按键名：a b x y  l1 r1 l2 r2  l3 r3
#             dpadUp dpadDown dpadLeft dpadRight  menu options
#
# 动作类型：
#   hotkey            发快捷键        keys: "cmd+return"
#   holdKey           按住不放        keys: "fn"    ← 用于「按住某键说话」型语音输入
#   doubleTapModifier 双击修饰键手势   modifier: "control"   （macOS 系统听写用这个）
#   activateWindow    切到某个窗口     app: "<bundleId>"  title: "<正则>"
#   cycleWindow       窗口巡逻         dir: next | prev
#   backToPrevious    回到上一个目标
#   mouseClick        鼠标点击         right: true|false
#
# 摇杆分工是固定的，不需要任何模式切换：
#   左摇杆 = 滚动（雷达菜单打开时自动变成选菜单）
#   右摇杆 = 鼠标光标
#   radial            打开雷达菜单     menu: "<菜单名>"
#   pushWindow        把当前最前窗口【追加】进巡逻队列（不用挑槽位）
#   bindWindow        把当前最前窗口绑到指定槽位（覆盖）  slot: 1
#   toggleHud         开关会话状态 HUD
#   shell             跑命令           command: "..."

input:
  deadzone: 0.20          # 摇杆死区（实测静息漂移到过 0.144）
  selectThreshold: 0.50   # 雷达菜单选中阈值，必须大于死区
  holdMs: 250             # 长按判定
  doubleTapMs: 300        # 双击判定窗口
  selectDwellMs: 150     # 雷达菜单换格的停留判定：推住这么久高亮才移过去，防手抖串格（0 = 立刻）
  # 手感参数。别在这里试数字 —— 打开控制面板拖滑块，一边推摇杆一边调，松手自动存回这里。
  mouseSpeed: 1500        # 右摇杆推到底时的像素/秒
  mouseCurve: 2.0         # 加速曲线：1=线性，越大则轻推越精细
  scrollSpeed: 9          # 左摇杆滚动灵敏度
  mouseStick: left       # 哪根摇杆管鼠标，另一根就管滚动（left / right）

osd:
  toastMs: 1800           # 切换提示停留多久（毫秒）。面板里有滑块，拖着调最直观。

bindings:
  a:  { action: hotkey, keys: "return" }
  b:
    tap:  { action: hotkey, keys: "escape" }
    hold: { action: backToPrevious }        # 在最近待过的两个目标之间来回跳

  # X = 语音输入（默认发 Fn 切换录音；按你的语音工具改成系统听写、Superwhisper 等对应的触发键）
  x:  { action: hotkey, keys: "fn" }

  y:
    tap:  { action: hotkey, keys: "cmd+c" }
    hold: { action: hotkey, keys: "cmd+v" }

  dpadUp:    { action: hotkey, keys: "up" }
  dpadDown:  { action: hotkey, keys: "down" }
  dpadLeft:  { action: hotkey, keys: "left" }
  dpadRight: { action: hotkey, keys: "right" }

  l1:
    tap:  { action: cycleWindow, dir: prev }
    hold: { action: quickSelect }

  r1:
    tap:  { action: cycleWindow, dir: next }
    hold: { action: radial, menu: actions }

  # Start 键打开控制面板（菜单栏太挤时的入口）
  menu:
    tap:  { action: showPanel }
    hold: { action: toggleHud }    # 长按 Start = 开关会话状态 HUD

  # Select 键 = 跳到刚跑完的那个 agent 会话（配合 scripts/padpilot-notify.sh）
  options:
    tap:  { action: gotoNotification }              # 短按 Select = 跳到最近跑完的那个
    hold: { action: radial, menu: waiting }         # 长按 Select = 列出所有在等你的，自己挑

  # 摇杆按下 = 鼠标左右键。右摇杆随时都能移光标，不需要切模式。
  l3: { action: mouseClick, right: false }
  r3: { action: mouseClick, right: true }

  l2: { action: hotkey, keys: "cmd+return" }     # 提交
  r2:
    tap:  { action: pushWindow }                  # 短按 R2 = 当前窗口一键入队
    hold: { action: radial, menu: bind }          # 长按 R2 = 绑定窗口到槽位

menus:
  # 窗口菜单同时也是「巡逻列表」，L1/R1 短按在这个列表里前后翻。
  # 这里的条目请按你自己的实际窗口改，或长按 R2 用手柄现场绑。
  windows:
    - { label: "Ghostty",  app: "com.mitchellh.ghostty" }
    - { label: "Chrome",   app: "com.google.Chrome" }
    - { label: "VS Code",  app: "com.microsoft.VSCode" }
    - { label: "Cursor",   app: "com.todesktop.230313mmzjcfr" }
    - { label: "GoLand",   app: "com.jetbrains.goland" }

  actions:
    - { label: "语音",   action: hotkey, keys: "fn" }
    - { label: "提交",   action: hotkey, keys: "cmd+return" }
    - { label: "中断",   action: hotkey, keys: "ctrl+c" }
    - { label: "全选",   action: hotkey, keys: "cmd+a" }
    - { label: "撤销",   action: hotkey, keys: "cmd+z" }
    - { label: "保存",   action: hotkey, keys: "cmd+s" }

  # bind 菜单是【内置】的，不用写在这里 ——
  # 它的槽位数量恒等于 windows 的容量（8 格），每格标出当前占着谁。
  # 手写的话就会出现「windows 加到第 6 项、bind 却只有 4 格」这种对不齐。

# 会话状态 HUD：屏幕角上常驻一小条，列出队列里每个目标在跑还是在等你。
# 状态是从终端标题开头那个字符读出来的（Claude Code 空闲 ✳、运行中 ◐◓◑◒），
# 不需要装任何东西、也不依赖 hook。
hud:
  enabled: false
  corner: topRight       # topLeft / topRight / bottomLeft / bottomRight
  refreshMs: 2000        # 每次刷新要走 AX 查一遍所有目标，别调太小
"""
}
