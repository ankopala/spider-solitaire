-- tests/deadend_smoke.lua —— M26 封闭残局的死局判定（终端验证，不需要 LÖVE）
--
-- 用法（必须在项目根目录运行）：
--   /opt/homebrew/bin/lua tests/deadend_smoke.lua
--
-- 为什么用手写牌局：真实发牌很难正好走到「stock 空」的残局，
-- 而那正是 deadend 唯一允许下结论的情形（有没有背面牌都可以）。
--
-- 兼容红线：只用 Lua 5.1 与 5.5 都有的写法。

local scriptPath = (arg and arg[0]) or ""
local root = string.match(scriptPath, "^(.*)/tests/[^/]*$")
if root and #root > 0 then
  package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
end

local const   = require("const")
local deadend = require("src.deadend")

-- ===== 断言小工具 =====
local passed, failed = 0, 0

local function check(name, cond)
  if cond then
    passed = passed + 1
    print("  [PASS] " .. name)
  else
    failed = failed + 1
    print("  [FAIL] " .. name)
  end
end

local function section(title)
  print("")
  print(title)
  print(string.rep("-", 62))
end

-- ===== 手写牌局工具 =====

local function card(suit, rank)
  return { suit = suit, rank = rank, faceUp = true }
end

-- 一组同花 K..A 的 13 张（便于造"可赢"的残局）
local function run(suit)
  local out = {}
  for r = 13, 1, -1 do out[#out + 1] = card(suit, r) end
  return out
end

local function emptyGame()
  local g = {
    tableau     = {},
    stock       = {},
    foundations = { spades = 0, hearts = 0, diamonds = 0, clubs = 0 },
    score       = 500,
    moves       = 0,
    difficulty  = 2,
  }
  for i = 1, const.COLS do g.tableau[i] = {} end
  return g
end

local function put(g, col, cards)
  for _, c in ipairs(cards) do
    g.tableau[col][#g.tableau[col] + 1] = c
  end
  return g
end

-- 局面签名：结果里不能改它
local function sig(g)
  local parts = {}
  for i = 1, const.COLS do
    local col = g.tableau[i]
    local t = {}
    for k = 1, #col do
      local c = col[k]
      t[#t + 1] = c.suit .. c.rank .. (c.faceUp and "u" or "d")
    end
    parts[i] = table.concat(t, ",")
  end
  local f = g.foundations
  return table.concat(parts, "|") .. "#" .. f.spades .. f.hearts .. f.diamonds .. f.clubs
    .. "#stock" .. #g.stock
end

-- ===== 1. 前提：closed =====
section("1. 什么时候允许下结论（closed）")

local gOpen = emptyGame()
put(gOpen, 1, { card("hearts", 4) })
check("stock 空 → closed", deadend.closed(gOpen) == true)

local gStock = emptyGame()
put(gStock, 1, { card("hearts", 4) })
gStock.stock = { { suit = "spades", rank = 2, faceUp = false } }
check("还有 stock → 不封闭", deadend.closed(gStock) == false)
check("不封闭时 check 只回 unknown", deadend.check(gStock) == "unknown")

local gDown = emptyGame()
put(gDown, 1, { { suit = "hearts", rank = 4, faceUp = false }, card("spades", 3) })
-- M26 第二版：封闭只要求 stock 空。背面牌是单调的（只会翻成正面），状态空间仍有限
check("有背面牌但 stock 空 → 仍然封闭", deadend.closed(gDown) == true)
check("有背面牌也能判 dead", deadend.check(gDown) == "dead")

local gEmpty = emptyGame()
check("空牌桌（stock 空、无牌）也算 closed", deadend.closed(gEmpty) == true)

-- ===== 2. 用户举的那个来回循环 =====
section("2. 「3 挪到 4 上，再挪回来」→ dead")

-- 4♥ 上面的 3♠ 能落到 4♠ 上；落过去之后又只能落回 4♥ —— 两个节点，谁都不是胜局
local gPing = emptyGame()
put(gPing, 1, { card("hearts", 4), card("spades", 3) })
put(gPing, 2, { card("spades", 4) })

check("这个局面确实是封闭的", deadend.closed(gPing) == true)
check("判定为 dead", deadend.check(gPing) == "dead")

-- 把那一手实际走出来，再判一次：还是 dead（走过的那一步没有改变结论）
local gPing2 = emptyGame()
put(gPing2, 1, { card("hearts", 4) })
put(gPing2, 2, { card("spades", 4), card("spades", 3) })
check("挪过去之后仍然 dead", deadend.check(gPing2) == "dead")

-- ===== 3. 能赢的残局要报 win，不是 dead =====
section("3. 能走完的残局 → win")

-- 7 组已在 foundation；桌上还剩最后一组拆成 K..2 和 A 两段。
-- 把 A♠ 落到 2♠ 上就补齐第 8 组 —— 应该被判成 win 而不是 dead。
local gWin = emptyGame()
gWin.foundations.spades = 4
gWin.foundations.hearts = 3
put(gWin, 1, (function()
  local out = {}
  for r = 13, 2, -1 do out[#out + 1] = card("spades", r) end
  return out
end)())
put(gWin, 2, { card("spades", 1) })
check("能补完第 8 组 → win", deadend.check(gWin) == "win")

-- 同样两段，但花色不同 → 凑不成组，且两人互相放不上 → dead
local gNoWin = emptyGame()
gNoWin.foundations.spades = 4
gNoWin.foundations.hearts = 3
put(gNoWin, 1, (function()
  local out = {}
  for r = 12, 2, -1 do out[#out + 1] = card("spades", r) end
  return out
end)())
put(gNoWin, 2, { card("hearts", 1) })
check("同样形状但花色不对 → dead", deadend.check(gNoWin) == "dead")

-- 已经收满 8 组（不该再被调用，但要有确定答案）
local gDone = emptyGame()
gDone.foundations.spades = 4
gDone.foundations.hearts = 4
check("已经 8 组 → win", deadend.check(gDone) == "win")

-- 翻牌：最后一组被一张背面 A♠ 压着 —— 先把 3♥ 挪走翻开它，A♠ 才能补完第 8 组
local gFlip = emptyGame()
gFlip.foundations.spades = 4
gFlip.foundations.hearts = 3
put(gFlip, 1, (function()
  local out = {}
  for r = 13, 2, -1 do out[#out + 1] = card("spades", r) end
  return out
end)())
put(gFlip, 2, { { suit = "spades", rank = 1, faceUp = false }, card("hearts", 3) })
check("需要先翻牌才能收最后一组 → win",
  deadend.check(gFlip) == "win")

-- 源列也可能凑成一组（game.collectCompleteSets 扫所有列）：
-- col1 = K♠..A♠ 上面还压着一张 3♥；把 3♥ 搬到 col2 的 4♦ 上 → 源列露出 K..A 被收走。
local gSrc = emptyGame()
gSrc.foundations.spades = 4
gSrc.foundations.hearts = 3
put(gSrc, 1, run("spades"))
put(gSrc, 1, { card("hearts", 3) })
put(gSrc, 2, { card("diamonds", 4) })
check("源列搬走尾巴露出的完整组也会被收走 → win",
  deadend.check(gSrc) == "win")

-- ===== 4. 列顺序无关（规范化） =====
section("4. 列的顺序不影响结论（规范化）")

local gA = emptyGame()
put(gA, 1, { card("hearts", 4), card("spades", 3) })
put(gA, 2, { card("spades", 4) })
put(gA, 3, { card("clubs", 9) })

local gB = emptyGame()
put(gB, 1, { card("clubs", 9) })
put(gB, 2, { card("hearts", 4), card("spades", 3) })
put(gB, 3, { card("spades", 4) })

check("同样的牌换列号 → 同样 dead",
  deadend.check(gA) == "dead" and deadend.check(gB) == "dead")

-- ===== 5. 预算：超了就 unknown，绝不冒充证明 =====
section("5. 预算用完了只能说 unknown")

-- 10 列各 5 张、杂乱无章的正面牌：可达状态远超一个小预算
local function messyGame()
  local g = emptyGame()
  local suits = { "spades", "hearts", "diamonds", "clubs" }
  local seed = 12345
  local function rnd(n)
    seed = (seed * 1103515245 + 12345) % 2147483648
    return (seed % n) + 1
  end
  for i = 1, const.COLS do
    for k = 1, 5 do
      g.tableau[i][k] = card(suits[rnd(4)], rnd(13))
    end
  end
  return g
end

local gBig = messyGame()
check("大残局 + 小预算 → unknown", deadend.check(gBig, { budget = 50 }) == "unknown")

-- ===== 6. 不改动牌局 =====
section("6. check 不修改牌局")

local g6 = emptyGame()
put(g6, 1, { card("hearts", 4), card("spades", 3) })
put(g6, 2, { card("spades", 4) })
local before = sig(g6)
deadend.check(g6)
check("牌桌 / foundation / stock 一字不变", sig(g6) == before)

-- ===== 7. 只读、空表、异常输入 =====
section("7. 边界输入不抛错")

check("nil 局面 → unknown（不是报错）",
  (function()
    local ok, res = pcall(deadend.check, nil)
    return ok and res == "unknown"
  end)())

check("缺 tableau 的局面 → unknown",
  (function()
    local ok, res = pcall(deadend.check, {})
    return ok and res == "unknown"
  end)())

-- ===== 8. 可暂停的 task（M27）=====
section("8. task：分帧推进，不卡界面")

check("stock 非空 → newTask 返回 nil", deadend.newTask(gStock) == nil)
check("有背面牌（stock 空）也能建 task", deadend.newTask(gDown) ~= nil)

local tPing = deadend.newTask(gPing)
check("newTask 接受封闭局面", tPing ~= nil)
check("step(0) 什么都不做", tPing:step(0) == nil)

local out, calls = nil, 0
while not out do
  out = tPing:step(1)          -- 一次只推一个状态
  calls = calls + 1
  if calls > 1000 then break end
end
check("逐个状态推进最终得到 dead", out == "dead")
check("结论与一次跑完一致", out == deadend.check(gPing))
check("出结论后再 step 仍是同一结果", tPing:step(1) == "dead")

-- 大局面 + 小预算：分帧推进也会在预算处停下并报 unknown
local gBig = messyGame()
local tBig = deadend.newTask(gBig, { budget = 50 })
local rBig = nil
for _ = 1, 100 do
  rBig = tBig:step(5)
  if rBig then break end
end
check("分帧推进到达预算 → unknown", rBig == "unknown")
check("unknown 与一次跑完一致", rBig == deadend.check(gBig, { budget = 50 }))

-- ===== 汇总 =====
print("")
print(string.rep("=", 62))
print(string.format("RESULT: %d passed, %d failed", passed, failed))
print(string.rep("=", 62))

if failed > 0 then os.exit(1) end
