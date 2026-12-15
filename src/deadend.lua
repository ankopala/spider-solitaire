-- src/deadend.lua —— 死局判定（封闭残局的穷尽搜索；纯逻辑，不引用 love，不改 g）
--
-- 【它回答什么】「这一局还有没有可能赢？」
--
--   只在【能证明】的条件下给答案：
--     · 输出 "dead"   —— 穷尽了从当前局面可达的每一个状态，没有一个能赢。是证明。
--     · 输出 "dead" 之外的任何东西 —— 都**不代表**这局有解，只代表没证明。
--
-- 【为什么是"stock 空"而不是"全部翻开"】
--   M26 第一版要求 stock 空 + 每张牌都 faceUp，太严了：实测里最常见的是
--   「stock 已经空了，但有些背面牌被压得再也翻不开」——那同样是死局，
--   而且玩家一眼就看得出，只是它们不满足"全部翻开"。
--
--   真正的封闭条件只有一条：**stock 空**。
--     · 不会再补牌进来（牌的集合固定）；
--     · 翻牌是单调的（背面只会变正面，不会变回去）；
--     · 收组只会让牌变少。
--   所以从任一局面出发可达的状态有限，穷尽它就是证明 —— 不管有没有背面牌。
--
-- 【规范化】
--   列的顺序不影响可解性（10 列的排列 10! 种等价），所以 key 把 10 列排序后拼接。
--   编码里带着 faceUp 位，所以"同一张牌翻没翻开"是两个不同状态。
--
-- 【它不做什么】
--   · 不证明"有解"（"win" 只说明搜到了一条路；没搜到就回 unknown，不是没解）；
--   · 不跑在 stock 非空的局面上（那等于完整求解器，游戏里跑不动）。
--
-- 兼容红线：只用 Lua 5.1 与 5.5 都有的写法（不用位运算）。

local const = require("const")

local M = {}

M.BUDGET = 12000         -- 默认最多展开多少个状态（超了返回 unknown）
-- 实测：某个 15 候选的残局要 ~6000 个状态才穷尽（4000 不够，8000 够）。
-- 配合 M26 的"按列共享 + 列字符串缓存"，12000 状态在 LuaJIT 下约 0.4 秒 ——
-- 只在 stall/stuck 且牌桌变过时算一次，不是每帧。

-- 编码：suit(1..4) * 32 + rank(1..13) * 2 + faceUp(0/1)  →  34..155
local SUIT_ID    = { spades = 1, hearts = 2, diamonds = 3, clubs = 4 }
local SUIT_BY_ID = { "spades", "hearts", "diamonds", "clubs" }

local function enc(c)
  return (SUIT_ID[c.suit] or 1) * 32 + c.rank * 2 + (c.faceUp and 1 or 0)
end

local function suitOf(v) return math.floor(v / 32) end
local function rankOf(v) return math.floor(v / 2) % 16 end
local function isUp(v)   return v % 2 == 1 end

-- 把一张牌翻到正面（编码 +1；背面是偶数、正面是奇数）
local function turnUp(v) return v + 1 end

-- ===== 前提 =====

-- 封闭：stock 没了 —— 不会再补牌进来，牌的集合固定。
-- 背面牌不影响封闭性：背面只会变正面（单调），状态空间仍然有限。
function M.closed(g)
  if not g or not g.tableau then return false end
  return #(g.stock or {}) == 0
end

-- ===== 编码世界里的规则 =====

-- 从 idx 到列尾是否可整组搬：全部正面、同花、连续降序
local function canPickUp(col, idx)
  if not isUp(col[idx]) then return false end
  for i = idx, #col - 1 do
    local a, b = col[i], col[i + 1]
    if not isUp(b) then return false end
    if suitOf(a) ~= suitOf(b) then return false end
    if rankOf(a) ~= rankOf(b) + 1 then return false end
  end
  return true
end

-- 落点：空列随便放；非空列要顶牌正面且点数大 1（不限花色）
local function canDrop(dst, movingRank)
  if #dst == 0 then return true end
  local top = dst[#dst]
  return isUp(top) and rankOf(top) == movingRank + 1
end

-- 列尾 13 张是不是同花 K..A 且全部正面（是就返回花色 id）
local function completeSet(col)
  local n = #col
  if n < 13 then return nil end

  local start = n - 12
  local first = col[start]
  if not isUp(first) or rankOf(first) ~= 13 then return nil end

  local suit = suitOf(first)
  for i = start, n do
    local v = col[i]
    if not isUp(v) then return nil end
    if suitOf(v) ~= suit then return nil end
    if rankOf(v) ~= 13 - (i - start) then return nil end
  end
  return suit
end

-- ===== 状态 =====
--
-- 性能注意（M26 第二版实测：15 个候选的残局 4000 状态就要 0.5 秒）：
--   · 列数组和它的字符串编码【按列共享】，一手只复制被改动的两列；
--   · 每列只在变化时重算一次字符串（colStr），规范化 key 只做 10 个字符串的排序。
--   每次搜索都深拷贝 10 列 + 重新编码所有牌（91 张）是之前的主要开销。

local function colStr(col)
  local buf = {}
  for k = 1, #col do buf[k] = string.char(col[k]) end
  return table.concat(buf)
end

-- 列顺序无关 → 排序后拼接就是规范化 key
local function keyOf(keys)
  local parts = {}
  for i = 1, const.COLS do parts[i] = keys[i] end
  table.sort(parts)
  return table.concat(parts, "\0")
end

-- 搬一段牌，然后依次执行规则里的自动动作：
--   ① 翻开源列露出来的新顶（若是背面）
--   ② 目标列凑成 K..A 就收组（可连锁）
--   ③ 收组后露出的新顶若是背面也翻开
-- 返回新牌桌（未改动的列沿用原引用）、新列 key、这一手收了几组。
local function applyMove(cols, keys, from, idx, to)
  local nc = {}
  for i = 1, const.COLS do nc[i] = cols[i] end

  -- 只复制被改动的两列
  local src = {}
  local osrc = cols[from]
  for k = 1, #osrc do src[k] = osrc[k] end

  local dst = {}
  local odst = cols[to]
  for k = 1, #odst do dst[k] = odst[k] end

  local count  = #src - idx + 1
  local moving = {}
  for k = 0, count - 1 do moving[k + 1] = src[idx + k] end
  for _ = 1, count do src[#src] = nil end
  for k = 1, count do dst[#dst + 1] = moving[k] end

  -- ① 源列新顶翻牌
  if #src > 0 and not isUp(src[#src]) then
    src[#src] = turnUp(src[#src])
  end

  -- ② 目标列收组（源列变短不会凑出新的 13 张组）
  local got = 0
  while completeSet(dst) do
    for _ = 1, 13 do dst[#dst] = nil end
    got = got + 1
    -- ③ 收走之后露出的新顶翻牌
    if #dst > 0 and not isUp(dst[#dst]) then
      dst[#dst] = turnUp(dst[#dst])
    end
  end

  nc[from] = src
  nc[to]   = dst

  local nk = {}
  for i = 1, const.COLS do nk[i] = keys[i] end
  nk[from] = colStr(src)
  nk[to]   = colStr(dst)

  return nc, nk, got
end

-- ===== 搜索 =====
--
-- 【为什么要拆成可暂停的 task（M27）】
--   有的残局要搜 10 万个状态才穷尽 —— 一次跑完要 5 秒，界面会冻住。
--   所以 BFS 拆成 Task：界面在 update 里每帧喂 `step(n)` 一点，永远不卡帧。
--   `M.check` 保留为"一次跑完"的便捷入口（测试与脚本用）。

local Task = {}
Task.__index = Task

-- 从当前局面建一个搜索任务。前提不满足（stock 还有牌）时返回 nil。
-- opts.budget 可以覆盖默认状态预算。
function M.newTask(g, opts)
  if not M.closed(g) then return nil end

  local budget = (opts and opts.budget) or M.BUDGET

  local startSets = 0
  for _, s in ipairs(SUIT_BY_ID) do
    startSets = startSets + (g.foundations[s] or 0)
  end

  local start, startKeys = {}, {}
  for i = 1, const.COLS do
    local col = {}
    for k, c in ipairs(g.tableau[i]) do col[k] = enc(c) end
    start[i]     = col
    startKeys[i] = colStr(col)
  end

  local t = setmetatable({
    budget = budget,
    queue  = { { cols = start, keys = startKeys, sets = startSets } },
    head   = 1,
    seen   = { [keyOf(startKeys)] = true },
    done   = 0,
    result = nil,
  }, Task)

  if startSets >= const.FOUND_COUNT then
    t.result = "win"
  end
  return t
end

-- 推进最多 maxStates 个状态。
--   有结论时返回 "dead" / "win" / "unknown"（之后再调用也返回同一个）；
--   还没搜完返回 nil。
function Task:step(maxStates)
  if self.result then return self.result end

  local n = 0
  local queue, seen = self.queue, self.seen

  while self.head <= #queue do
    if n >= maxStates then return nil end

    local st = queue[self.head]
    self.head = self.head + 1
    self.done = self.done + 1
    n = n + 1

    if self.done > self.budget then
      self.result = "unknown"
      return self.result
    end

    local cols, keys, sets = st.cols, st.keys, st.sets

    for c = 1, const.COLS do
      local src = cols[c]
      local len = #src

      for idx = 1, len do
        if canPickUp(src, idx) then
          local r = rankOf(src[idx])

          for d = 1, const.COLS do
            if d ~= c then
              local dst = cols[d]
              local legal
              if #dst == 0 then
                legal = (idx > 1)         -- 整列搬到空列：规范化后是同一个状态
              else
                legal = canDrop(dst, r)
              end

              if legal then
                local nc, nk, got = applyMove(cols, keys, c, idx, d)
                local ns = sets + got

                if ns >= const.FOUND_COUNT then
                  self.result = "win"
                  return self.result
                end

                local key = keyOf(nk)
                if not seen[key] then
                  seen[key] = true
                  queue[#queue + 1] = { cols = nc, keys = nk, sets = ns }
                end
              end
            end
          end
        end
      end
    end
  end

  self.result = "dead"
  return self.result
end

-- 一次跑完（便捷入口，测试 / 脚本用）。
--
-- 返回值：
--   "dead"    可达状态搜完了，没有一个能赢 —— 这是证明
--   "win"     找到一条能收满 8 组的路
--   "unknown" 前提不满足（stock 还有牌）或超预算
function M.check(g, opts)
  local t = M.newTask(g, opts)
  if not t then return "unknown" end
  return t:step(math.huge)
end

return M
