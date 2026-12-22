-- src/deadend.lua —— 死局判定（封闭残局的穷尽搜索；纯逻辑，不引用 love，不改 g）
--
-- 【它回答什么】「这一局还有没有可能赢？」
--
--   只在【能证明】的条件下给答案：
--     · 输出 "dead"   —— 穷尽了从当前局面可达的每一个状态，没有一个能赢。是证明。
--     · 输出 "dead" 之外的任何东西 —— 都**不代表**这局有解，只代表没证明。
--
-- 【为什么是"stock 空"而不是"全部翻开"】
--   真正的封闭条件只有一条：**stock 空**。
--     · 不会再补牌进来（牌的集合固定）；
--     · 翻牌是单调的（背面只会变正面，不会变回去）；
--     · 收组只会让牌变少。
--   所以从任一局面出发可达的状态有限，穷尽它就是证明 —— 不管有没有背面牌。
--   有背面牌只是"翻牌单调"而不是死局；那些牌永远翻不开时，穷尽同样会得出 dead。
--
-- 【规范化 / 判重】
--   列的顺序不影响可解性（10 列的排列 10! 种等价）→ 状态按"列的多重集"处理：
--   列哈希用滚动多项式（同列内顺序敏感），整桌哈希 = 各列哈希之和 mod 2^40
--   —— 加法交换律天然把列顺序折叠掉，不用排序字符串。
--   用两个不同基的 40-bit 哈希拼成 10 字节 key（碰撞概率对几十万状态约 1e-13）。
--
-- 【搜索（M29 优化）】
--   · 迭代 DFS 显式栈（不是 BFS 队列）：证明 dead 仍要穷尽全部可达状态，
--     但内存只留未展开的栈 + 已见 key，不用把上百万状态整桌留在队列里；
--     找到能赢的线也能早停。
--   · 只复制被改动的那两列；其它列沿用引用。
--   · 跳过整列搬到空列（规范化后同一状态）与内容完全相同的源列 / 目标列。
--   · 每帧 step(n) 可暂停（M27 起界面后台分帧跑）。
--
-- 【它不做什么】
--   · 不证明"有解"（"win" 只说明搜到了一条路；没搜到就回 unknown，不是没解）；
--   · 不跑在 stock 非空的局面上（那等于完整求解器，游戏里跑不动）。
--
-- 兼容红线：只用 Lua 5.1 与 5.5 都有的写法（不用位运算）。

local const = require("const")

local M = {}

M.BUDGET = 12000         -- 默认最多展开多少个状态（超了返回 unknown）
-- 12k 状态：优化后 Lua 5.5 约 0.4 秒、LuaJIT 约 0.3 秒。
-- 只在"stock 空且没有立刻有进展的走法"时由 playing 起一个后台任务分帧跑（默认预算 250k）。

-- 编码：suit(1..4) * 32 + rank(1..13) * 2 + faceUp(0/1)  →  34..155
local SUIT_ID    = { spades = 1, hearts = 2, diamonds = 3, clubs = 4 }
local SUIT_BY_ID = { "spades", "hearts", "diamonds", "clubs" }

local function enc(c)
  return (SUIT_ID[c.suit] or 1) * 32 + c.rank * 2 + (c.faceUp and 1 or 0)
end

-- 解码表：比反复 floor/mod 快
local RANK, SUIT, ISUP = {}, {}, {}
for code = 0, 159 do
  RANK[code] = math.floor(code / 2) % 16
  SUIT[code] = math.floor(code / 32)
  ISUP[code] = (code % 2 == 1)
end

-- ===== 前提 =====

-- 封闭：stock 没了 —— 不会再补牌进来，牌的集合固定。
-- 背面牌不影响封闭性：背面只会变正面（单调），状态空间仍然有限。
function M.closed(g)
  if not g or not g.tableau then return false end
  return #(g.stock or {}) == 0
end

-- ===== 哈希（列顺序无关的规范化 key）=====
--
-- 单列：h = (((v1)*B + v2)*B + v3)... mod 2^40。
--   P=2^40、B<2^12 时 h*B < 2^52，所有中间整数在 double 里都精确（Lua 5.1 没有整数类型）。
-- 整桌：H = Σ 列哈希 mod P —— 加法交换，列怎么排都一样（列序无关）。
-- ⚠ 不能把"每张牌按位置加权后求和"当哈希：那样把同一张牌追加到不同列，
--   总和的增量相同，会把两个不同的牌桌误判成同一个状态（曾踩过的坑）。
local P  = 1099511627776            -- 2^40
local B1 = 4093
local B2 = 4051

local function colHash(col)
  local a, b = 0, 0
  for k = 1, #col do
    local v = col[k]
    a = (a * B1 + v) % P
    b = (b * B2 + v) % P
  end
  return a, b
end

local function packKey(a, b)
  local a1 = a % 256; a = math.floor(a / 256)
  local a2 = a % 256; a = math.floor(a / 256)
  local a3 = a % 256; a = math.floor(a / 256)
  local a4 = a % 256; a = math.floor(a / 256)
  local b1 = b % 256; b = math.floor(b / 256)
  local b2 = b % 256; b = math.floor(b / 256)
  local b3 = b % 256; b = math.floor(b / 256)
  local b4 = b % 256; b = math.floor(b / 256)
  return string.char(a1, a2, a3, a4, a,
                     b1, b2, b3, b4, b)
end

-- ===== 编码世界里的规则 =====

-- 列尾 13 张是不是同花 K..A 且全部正面
local function completeSet(col)
  local n = #col
  if n < 13 then return false end
  local k = n - 12
  local v = col[k]
  if not ISUP[v] or RANK[v] ~= 13 then return false end
  local suit = SUIT[v]
  for j = k + 1, n do
    local w = col[j]
    if not ISUP[w] or SUIT[w] ~= suit or RANK[w] ~= 13 - (j - k) then
      return false
    end
  end
  return true
end

-- ===== 搜索 =====
--
-- 【为什么要拆成可暂停的 task（M27）】
--   有的残局要搜几万到上百万个状态才穷尽 —— 一次跑完会冻住界面。
--   所以搜索拆成 Task：界面在 update 里每帧喂 `step(n)` 一点，永远不卡帧。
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
  if startSets >= const.FOUND_COUNT then
    return setmetatable({ result = "win" }, Task)
  end

  local cols = {}
  local h1, h2 = 0, 0
  for i = 1, const.COLS do
    local col = {}
    for k, c in ipairs(g.tableau[i]) do col[k] = enc(c) end
    cols[i] = col
    local a, b = colHash(col)
    h1 = (h1 + a) % P
    h2 = (h2 + b) % P
  end

  local key = packKey(h1, h2)
  return setmetatable({
    budget = budget,
    stack  = { { cols = cols, h1 = h1, h2 = h2, sets = startSets } },
    seen   = { [key] = true },
    done   = 0,
    result = nil,
  }, Task)
end

-- 推进最多 maxStates 个状态。
--   有结论时返回 "dead" / "win" / "unknown"（之后再调用也返回同一个）；
--   还没搜完返回 nil。
function Task:step(maxStates)
  if self.result then return self.result end

  local n = 0
  local stack, seen = self.stack, self.seen
  local budget = self.budget

  while #stack > 0 do
    if n >= maxStates then return nil end

    local st = stack[#stack]
    stack[#stack] = nil
    self.done = self.done + 1
    n = n + 1

    if self.done > budget then
      self.result = "unknown"
      return self.result
    end

    local cols = st.cols
    local ch1, ch2, clen = {}, {}, {}
    for c = 1, const.COLS do
      local col = cols[c]
      local a, b = colHash(col)
      ch1[c], ch2[c], clen[c] = a, b, #col
    end
    local sets = st.sets
    local h1, h2 = st.h1, st.h2

    for c = 1, const.COLS do
      local slen = clen[c]
      if slen > 0 then
        -- 内容完全相同的源列是等价的（只有列顺序不同）→ 只从第一个出发
        local dup = false
        for p = 1, c - 1 do
          if clen[p] == slen and ch1[p] == ch1[c] and ch2[p] == ch2[c] then
            dup = true
            break
          end
        end

        if not dup then
          local src = cols[c]

          -- 可整组搬的起点：从顶往下扫，suffix 必须全部正面、同花、连续降序
          local picks, pn = {}, 0
          local ok = true
          local prevSuit, prevRank
          for k = slen, 1, -1 do
            local v = src[k]
            if not ISUP[v] then ok = false end
            if ok and k < slen then
              if SUIT[v] ~= prevSuit or RANK[v] ~= prevRank + 1 then ok = false end
            end
            if ok then
              pn = pn + 1
              picks[pn] = k
            end
            prevSuit, prevRank = SUIT[v], RANK[v]
          end

          for pi = 1, pn do
            local idx = picks[pi]
            local r = RANK[src[idx]]

            -- 内容完全相同的目标列也只试第一个（包括多个空列）
            local triedH1, triedH2, triedLen = {}, {}, {}
            local tried = 0

            for d = 1, const.COLS do
              if d ~= c then
                local dlen = clen[d]
                local isDup = false
                for q = 1, tried do
                  if triedLen[q] == dlen and triedH1[q] == ch1[d] and triedH2[q] == ch2[d] then
                    isDup = true
                    break
                  end
                end

                if not isDup then
                  tried = tried + 1
                  triedLen[tried], triedH1[tried], triedH2[tried] = dlen, ch1[d], ch2[d]

                  local dst = cols[d]
                  local legal
                  if dlen == 0 then
                    legal = (idx > 1)       -- 整列搬到空列：规范化后是同一个状态
                  else
                    local top = dst[dlen]
                    legal = ISUP[top] and RANK[top] == r + 1
                  end

                  if legal then
                    -- 新源列：截掉搬走的尾巴；露出的新顶若是背面则翻开
                    local nslen = idx - 1
                    local nsrc = {}
                    for k = 1, nslen do nsrc[k] = src[k] end
                    if nslen > 0 and not ISUP[nsrc[nslen]] then
                      nsrc[nslen] = nsrc[nslen] + 1
                    end

                    -- 源列也可能因露出列尾而凑成一组（game.collectCompleteSets 扫所有列）
                    local sgot = 0
                    while completeSet(nsrc) do
                      local nd = #nsrc
                      for _ = 1, 13 do
                        nsrc[nd] = nil
                        nd = nd - 1
                      end
                      sgot = sgot + 1
                      if nd > 0 and not ISUP[nsrc[nd]] then
                        nsrc[nd] = nsrc[nd] + 1
                      end
                    end

                    -- 新目标列：追加搬来的整段
                    local ndst = {}
                    for k = 1, dlen do ndst[k] = dst[k] end
                    for k = idx, slen do ndst[dlen + k - idx + 1] = src[k] end

                    -- 目标列凑成一组就收走；收完露出的新顶若是背面也翻开（可连锁）
                    local got = sgot
                    while completeSet(ndst) do
                      local nd = #ndst
                      for _ = 1, 13 do
                        ndst[nd] = nil
                        nd = nd - 1
                      end
                      got = got + 1
                      if nd > 0 and not ISUP[ndst[nd]] then
                        ndst[nd] = ndst[nd] + 1
                      end
                    end

                    local nsets = sets + got
                    if nsets >= const.FOUND_COUNT then
                      self.result = "win"
                      return self.result
                    end

                    local a1, b1 = colHash(nsrc)
                    local a2, b2 = colHash(ndst)
                    local nh1 = (h1 - ch1[c] - ch1[d] + a1 + a2) % P
                    local nh2 = (h2 - ch2[c] - ch2[d] + b1 + b2) % P
                    local key = packKey(nh1, nh2)

                    if not seen[key] then
                      seen[key] = true
                      local nc = {}
                      for i = 1, const.COLS do nc[i] = cols[i] end
                      nc[c] = nsrc
                      nc[d] = ndst
                      stack[#stack + 1] = { cols = nc, h1 = nh1, h2 = nh2, sets = nsets }
                    end
                  end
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
