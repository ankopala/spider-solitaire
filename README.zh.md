# 蜘蛛纸牌 Spider Solitaire

经典蜘蛛纸牌：104 张牌、八组收满，零第三方库、零图片资源。用 Lua 从零写给
[LÖVE](https://love2d.org) 11.5 —— 每一张牌都是 `love.graphics` 画出来的，
整个项目就是代码加一个字体。

[English](README.md)

![牌桌](docs/screenshots/play.png)

| 主菜单 | 结算 |
| --- | --- |
| ![菜单](docs/screenshots/menu.png) | ![结算](docs/screenshots/won.png) |

## 特性

- **1 / 2 / 4 花色** —— 经典的三档难度。
- **点击或拖拽** —— 选一段牌再点一列，或者直接拖过去松手。
- **撤销与重做** —— 最多撤回 100 步，也能再放回去；被拒绝的移动不会进栈。
  按住 `Z`（`U`）或 `Y` 不放会连续撤销 / 重做：按得越久越快，有上限。
- **复盘** —— 游戏中按 `V`，或在结算屏点 *Review*，从开局一步步回看整局。
  按住方向键不放会一直往下翻，按得越久翻得越快。
- **已存战局** —— 一局结束（赢了，或点换新局）时会问要不要留个复盘。
  存下来的局在菜单 *Saved deals* 里，点开就是同一套复盘屏。最多保留最近 20 局，
  每行末尾写着那一局的种子。
- **提示** —— auto 模式只在能确定地说点什么时出声：没有走法、可以补牌，或**已经证明**
  这局赢不了。button 模式等你按 `H`；连按 `H` 在全部候选之间轮换。
  不立刻翻牌/收组的 quiet move 也照常给候选（它可能是在为收组铺路）——
  不再有会被误读成"没救了"的 stall 警告。

  stock 空了以后，后台会用封闭残局的穷尽搜索尝试证明赢不了。只有真的搜完证明
  dead，底部才显示 `this deal cannot be won`；预算用尽或反过来搜到了能赢的线，
  都不下任何结论。大残局可能需要几十万个状态，搜索分帧跑，窗口不会卡；
  完全无路可走、而证明还在进行时，底部只显示中性的 `checking...`。
- **种子** —— 每一局都有一个 10 位种子。在 Esc / 认输 / 结算面板一键复制，
  到种子屏粘贴，同样的 104 张牌会原样回来。
- **统计** —— 微软计分（500 起，每移动一步 −1，每收一组 +100），
  最高分与胜率按难度分开记。
- **自动存档** —— 每走一步就把这一局写到盘上，崩溃或关窗口都不会丢：下次启动
  菜单上直接有 *Continue*。棋谱也一起存，所以重启之后复盘照样能用。
- **窗口可缩放** —— 内部固定 1280×720，letterbox 缩放到你拖出来的任何尺寸。

规则、发牌、撤销、提示搜索都在不碰 `love.*` 的模块里。所以整套游戏逻辑能在
终端里跑测试，不用开窗口。

游戏内文案目前是英文，只有窗口标题中英双语。自带的 DejaVu Sans 不含中文字形，
所以中文化只需要两样东西：一份支持中文的字体，和 `src/text.lua` ——
所有面向玩家的文字都在这一个文件里。

## 运行环境

[LÖVE 11.5](https://love2d.org)，别的都不需要。想跑测试才需要 `lua`（5.1 或更新）。

## 运行

```sh
# macOS
/Applications/love.app/Contents/MacOS/love /path/to/spider-solitaire

# Linux
love /path/to/spider-solitaire

# Windows
"C:\Program Files\LOVE\love.exe" C:\path\to\spider-solitaire
```

Windows 上也可以直接把项目文件夹拖到 `love.exe` 上。

## 玩法

标准蜘蛛规则，只列最容易记错的那几条：

| 规则 | |
| --- | --- |
| 叠放 | 任何比它大 1 的牌都能放，**不限花色**。 |
| 整组移动 | 只有同花连续的降序段能整组搬。混花色可以叠，但之后只能一张一张挪。 |
| 空列 | 什么都能放，不限于 K。 |
| 补牌 | 点牌库（stock），每列各补一张。**十列都必须有牌** —— 绝大多数局就是死在这一条上。 |
| 胜利 | 同花 K→A 会自动收进完成区（foundation），集满八组即胜。 |

## 操作

**主菜单** —— `↑` `↓` 或 `W` `S` 移动焦点，`Enter` / `Space` 确认。
有存档时最上面一项是 *Continue*；*Start* 永远是开一副新牌。存过战局之后，
菜单里还会多出一项 *Saved deals*。

**设置** —— `1` `2` `4` 选难度，`H` 切换提示方式，`Esc` 返回。

**牌桌上**

| 键 | |
| --- | --- |
| 点击 / 拖拽 | 移动一段牌 |
| 点右上角 *Resign* | 打开认输面板：重开这一局 / 换新局 / 继续玩 |
| `Z`、`Ctrl+Z`、`U` | 撤销（按住不放连续撤，越按越快） |
| `Y`、`Ctrl+Y` | 重做（把刚撤掉的那一步放回来；按住连续重做） |
| `V` | 复盘这一局，逐步回看 |
| `H` | 提示；再按一次看下一个候选 |
| `Esc` | 取消选中；没有选中时，先问一句再离开牌桌 |
| `R` | 重新发牌 —— 换一个新种子，不是重放这一局 |
| `D` | 把牌局打到终端 |
| `F1` | 调试浮层 |

按住 `Z` / `U` 或 `Y` 不放会连续撤销 / 重做：先等一小段，然后越走越快，
最快约每秒 22 步，松手就停。和复盘翻页共用同一条按住连发曲线。

**种子屏** —— `0`–`9` 输入，`V` 粘贴（`Cmd+V` / `Ctrl+V` 同样有效），
`Backspace` 退一位，`Delete` 清空，`Enter` 开局，`Esc` 返回。

**面板** —— `C` 在 Esc、认输、结算三个面板上复制种子。Esc 面板的四个出口是：
继续玩 / 重开这一局 / 换新局 / 回主菜单；只有**换新局**会记一局败，另外三个不动统计。
认输面板的 `1` `2` `3` 是：重开这一局 / 换新局 / 继续玩。结算屏 `Enter` 或 `R`
再来一局，`Esc` 或 `M` 回主菜单，`V` 进复盘。

**复盘屏** —— `←` `→` 逐步，`Home` / `End` 跳到两头，`Esc` 或 `V` 回到原来那一屏。
按住方向键不放会连续翻页：先等一小段，然后越翻越快，最快约每秒 22 步；
松手就停在这一步。

**已存战局** —— `↑` `↓` 选择，`Enter` 打开复盘，`Esc` 回主菜单。每行末尾是那一局的
种子，看上的局把数字打进 *Play a seed*，就能用同样的 104 张牌再发一遍。

**存档提示** —— 赢了或点换新局之后，`←` `→` 选择，`Enter` 确认，
`Esc` 跳过并继续。

## 种子

一局的身份是 `(seed, difficulty)` —— 同一个种子换个难度就不是同一副牌，
所以两半都要显示。种子范围 `0` 到 `9999999999`，显示时补零，
直接交给 `love.math.newRandomGenerator(seed)`：同一个数字，在任何机器上发出同一副牌。

## 设置与存档

三个纯文本 `key=value` 文件，放在同一个目录里：

- `settings.txt` —— 难度、提示方式、最高分、胜局与总局数。
- `archive.txt` —— 最多 20 局**已结束的战局**，每条只有一个种子、难度、结果和棋谱。
  *Saved deals* 读的就是它。某一条写坏了只会跳过它自己，其余照常加载。
- `save.txt` —— **正在进行的那一局。** 每走一步就整份覆盖：移牌、补牌、收组、
  撤销、重发都算。关掉窗口、崩溃、重启之后，菜单最上面会多出 **Continue**，
  副标题写着那一局的难度和步数。唯一不带走的是撤销历史 —— 能接着打，
  但不能撤销到退出之前。棋谱保留着，所以 *Review* 照样可用。

`save.txt` 在这一局有结果时消失：赢了会清掉，开新局会覆盖。主动回菜单则保留，
所以"先挂着、下次接着玩"也成立。

路径：

- macOS：`~/Library/Application Support/LOVE/spider/`
- Windows：`%APPDATA%\LOVE\spider\`
- Linux：`~/.local/share/love/spider/`

删掉任意一个就是全新开始。三个都不会让游戏起不来：`settings.txt` 读不懂的字段
退回默认值，`save.txt` 只要有一处不合法就当作"没有存档"，`archive.txt` 只丢弃
解析不了的那几条。存档被接受之前，里面每一张牌都会对着完整的 104 张核对一遍 ——
手改过的文件变不出一副牌重复或少牌错牌的牌桌。

## 打包成 `.love`

`.love` 就是一个根目录下放着游戏的 zip：

```sh
cd spider-solitaire
zip -9 -r Spider.love main.lua conf.lua const.lua src assets
```

打包后验一下：`unzip -l Spider.love` 里 `main.lua` 必须在最外层而不是某个文件夹里，
再用 `love Spider.love` 跑一遍。

要发 Windows 独立程序，把包接在官方运行时后面：
`cat love.exe Spider.love > Spider.exe`，再把 `love-11.5-win64` 里那七个 DLL 放在旁边。

## 项目结构

```
main.lua            窗口、缩放、事件转发
conf.lua            窗口尺寸、标题、存档目录名
const.lua           所有几何数值与颜色
src/
  card.lua          牌的构造、rank <-> 显示文字
  deck.lua          建牌堆、Fisher-Yates、发牌
  rules.lua         canPickUp / canDrop / 成组检测
  game.lua          牌桌、牌库、完成区、撤销/重做、棋谱
  layout.lua        虚拟坐标与命中检测
  hint.lua          候选扫描与排序
  holdrepeat.lua    按住连发的加速曲线（复盘翻页与撤销/重做共用）
  deadend.lua       封闭残局的穷尽死局证明（DFS + 哈希）
  seed.lua          种子范围、格式化、粘贴解析
  persist.lua       设置的编码与解码
  savegame.lua      当前这一局的自动存档
  archive.lua       已存战局：编码、校验、重放
  anim.lua          动画队列
  render.lua        全部绘制
  ui.lua            按钮与面板
  text.lua          所有面向玩家的文案
  seedbox.lua       种子方框 + 复制按钮
  dev.lua           调试键用的假结算数据
  statemachine.lua  字符串状态 + 派发表
  states/           menu、settings、seed、playing、leave、resign、won、review、saveask、saved
tests/              终端测试脚本
assets/fonts/       DejaVu Sans（单独许可）
```

## 测试

十三个脚本、1334 条断言，不用任何框架：

```sh
for f in tests/*_smoke.lua; do lua "$f"; done
```

每个脚本最后打一行 `RESULT: N passed, 0 failed`。覆盖发牌、合法性、成组、
补牌、撤销与重做、复盘、已存战局、动画不变量、提示排序、死局搜索、
设置落盘、自动存档格式、种子处理与状态机。

## 调试键

用 `SPIDER_DEV=1` 启动会多两个快捷键：`W` 造一副已收满的假牌局，`J` 直接跳到结算屏。
默认关闭 —— 环境变量不可能被打进分发包。

## 许可

MIT，见 [LICENSE](LICENSE)。自带的 DejaVu Sans 字体沿用其自身许可，
见 [assets/fonts/DejaVuSans-LICENSE.txt](assets/fonts/DejaVuSans-LICENSE.txt)。
