-- src/hint.lua —— 「下一步该走哪」的判定（纯逻辑）
--
-- 【重要】本文件不引用 love，也【不修改 g】—— 所以能在终端跑测试（tests/hint_smoke.lua）。
--
-- 判定方式就是穷举，但有两个刻意的选择：
--
-- ① 不自己再写一遍「从列尾回溯同花降序尾巴」的算法，而是直接调 rules.canPickUp 逐 index 试。
--    10 列 × 13 张 × 10 个落点 ≈ 1700 次调用，一次操作算一次，微秒级；
--    换来的是「提示」和「真正搬牌」共用一份规则 —— 不会出现"提示说能走、实际走不了"。
--
-- ② 【不是找到第一个就返回，而是全部扫完挑最好的】。
--    这一点是 2026-10-19 补的，原版"找到就返回"有个很烦的副作用：
--    扫描顺序固定（列 1→10、index 1→…、目标 1→10），于是它会机械地给出
--    「A 列 → B 列」，玩家照做之后，下一次又从 B 列开始扫、又给出「B 列 → A 列」。
--    实测 60 局全部出现这种往返循环（69 次连续两步互为逆操作）。
--    牌并没有真的无路可走 —— 只是提示在指着一手毫无意义的手。
--
-- 兼容红线：只用 Lua 5.1 与 5.5 都有的写法。

local const = require("const")
local game  = require("src.game")     -- 只为复用 canDealFromStock；game 不反向依赖本文件
local rules = require("src.rules")

local M = {}

-- 这一手挪过去之后，目标列的列尾会不会【正好凑成一组】（同花 K..A、全部翻开）？
-- 会的话 game.tryMove 随后会自动收组（game.collectCompleteSets）—— 那也是真进展，
-- 而且收走 13 张后露出的新顶若是背面还会翻开（M28）。
-- （源列搬走一段后露出列尾也可能凑成组：见下面的 wouldCollectSource。）
local function wouldCollect(src, idx, dst)
  local count = #src - idx + 1
  local m     = #dst
  local n     = m + count
  if n < 13 then return false end

  local start = n - 12
  local function at(j)
    if j <= m then return dst[j] end
    return src[idx + (j - m - 1)]
  end

  local first = at(start)
  if not first.faceUp or first.rank ~= 13 then return false end

  local suit = first.suit
  for j = start, n do
    local c = at(j)
    if not c.faceUp or c.suit ~= suit or c.rank ~= 13 - (j - start) then
      return false
    end
  end
  return true
end

-- 源列搬走一段后，露出的列尾本身会不会凑成一组？
-- game.collectCompleteSets 是扫所有列的，不只目标列。新顶若是背面会先被翻开，
-- 所以只有 idx-1 那张允许是背面；其余 12 张必须已经正面。
local function wouldCollectSource(src, idx)
  local n = idx - 1
  if n < 13 then return false end

  local start = n - 12
  local first = src[start]
  if not first.faceUp or first.rank ~= 13 then return false end

  local suit = first.suit
  for j = start, n do
    local c = src[j]
    if c.suit ~= suit or c.rank ~= 13 - (j - start) then return false end
    if j < n and not c.faceUp then return false end
  end
  return true
end

-- ===== 候选打分 =====
--
-- 分数只用来【排序】，不参与"有没有路"的判定 —— 这一点很重要：
-- 就算所有候选都是 0 分，局面依然是"有牌可动"，不能谎报死局。
--
-- 蜘蛛纸牌里唯一会产出【新信息】的动作就是「翻开一张背面牌」：
-- 别的动作都只是在已知的牌之间挪来挪去。所以它一项就占了 100 分，
-- 其余几项只是用来打破平局、让提示看起来"像个会玩的人在指路"。
local function scoreOf(g, move)
  local src  = g.tableau[move.from]
  local dst  = g.tableau[move.to]
  local card = src[move.index]
  local s    = 0

  -- ① 搬走之后，原列的新顶牌是背面 → 会翻开一张新牌（真进展）
  if move.index > 1 and not src[move.index - 1].faceUp then
    s = s + 100
  end

  -- ①b 这一手会让目标列凑成一组 → 自动收组（M28：这也是进展，不是原地踏步）
  if move.collects then
    s = s + 100
  end

  -- ② 落到同花牌上 → 正在朝"凑成一组"的方向走
  local top = dst[#dst]
  if top and top.suit == card.suit then
    s = s + 60
  end

  -- ③ 把整列搬走 → 腾出一个空列。
  --    ⚠ 只在 stock 已空时才算好事：game.canDealFromStock 要求【10 列全非空】，
  --    所以库存还有牌的时候清空一列，等于自己把补牌的路堵死了 —— 那不是进展。
  if move.index == 1 and #g.stock == 0 then
    s = s + 25
  end

  -- ④ 落到空列 → 能当临时缓冲区，但比不上同花接续
  if #dst == 0 then
    s = s + 10
  end

  return s
end

-- 排序规则：分数降序；同分按 (from, index, to) 升序。
--
-- 【为什么这构成了严格全序】
--   扫描顺序是 c → i → d，而 (from, index, to) 的三元组在扫描中唯一，
--   所以任意两个候选都不会"完全相等"，比较器不会出现平局。
--   这意味着 table.sort 的不稳定性对结果没有任何影响 —— 排序结果唯一。
--   同时它也就是老 findMove 的"同分留先扫到的"语义（先扫到的 = 三元组最小的）。
--
-- ⚠ 不能用 a.score <= b.score：Lua 会抛 invalid order function。
local function byRank(a, b)
  if a.score ~= b.score then return a.score > b.score end
  if a.from  ~= b.from  then return a.from  < b.from  end
  if a.index ~= b.index then return a.index < b.index end
  return a.to < b.to
end

-- 一次扫描，两种产物：
--   collect=false → 只返回择优的那一手（findMove / F1 浮层用，零分配）
--   collect=true  → 返回全部候选，排好序（连按 H 循环用）
--
-- ⚠ 保留"严格大于"：同分时留先扫到的那个。改成 >= 会让 findMove 的答案
--   变成"同分里最后扫到的"，hint_smoke 有 7 条断言直接锁着具体是哪一手。
local function scan(g, collect)
  -- 上一步走的是哪两列。只用来给"原路搬回去"扣分，不禁止 ——
  -- 真要说只有这一步能走时，它仍然是答案（宁可给个笨答案，也不谎报无路）。
  local avoid = g.lastMove

  local best, bestScore = nil, nil
  local list = collect and {} or nil

  for c = 1, const.COLS do
    local src = g.tableau[c]

    for i = 1, #src do
      if rules.canPickUp(src, i) then          -- 单张正面牌恒为 true
        local rank = src[i].rank

        for d = 1, const.COLS do
          if d ~= c then
            local dst = g.tableau[d]

            local legal
            if #dst == 0 then
              legal = (i > 1)                  -- 整列搬到空列 = 原地换位，不算
            else
              legal = rules.canDrop(dst, rank)
            end

            if legal then
              local move = {
                from  = c,
                index = i,
                to    = d,
                count = #src - i + 1,
                -- 这一手会不会翻开一张背面牌。蜘蛛纸牌里这是【唯一】产出新信息的动作，
                -- 所以它同时决定了 hint 的排序，以及"是不是只剩无意义的挪动"。
                flips = (i > 1 and not src[i - 1].faceUp) or false,
                -- M28/M29：凑成一组也产出新信息（收组会翻开下面露出的牌）。
                -- 目标列和源列都可能凑成一组（规则收组扫所有列）。
                collects = wouldCollect(src, i, dst) or wouldCollectSource(src, i),
              }
              local s = scoreOf(g, move)

              -- 上一步刚把这叠牌从 d 搬到 c，现在又想搬回去 → 纯粹往返。
              -- -500 保证它排在所有候选最后；但真没别的可走时它还是会被选中。
              -- M26：给它一个 reverse 标记，status 据此认出"这手走了等于没走"，
              -- 不再把它当成有效进展（否则提示会指着 3 挪过去、再指着 3 挪回来）。
              local reverse = avoid and avoid.from == move.to and avoid.to == move.from
              if reverse then
                s = s - 500
              end
              move.reverse = reverse or nil

              move.score = s
              if collect then list[#list + 1] = move end
              if not best or s > bestScore then     -- 同分保留先找到的（确定性）
                best, bestScore = move, s
              end
            end
          end
        end
      end
    end
  end

  if not collect then return best end

  table.sort(list, byRank)
  return list
end

-- 找一手能走的牌。找到就返回 { from, index, to, count, score }，否则 nil。
--
-- ⚠ 空列必须单独处理。rules.canDrop 对空列恒为 true，照直写的话
--   【只要场上有一个空列，就永远"有路"】—— 而收组之后经常会出现空列，
--   于是这个判定永远不会报"无路可走"，整个功能等于废掉。
--
--   但「把一整列原封不动搬到空列」只是原地换个位置，不产生任何新机会，
--   所以排除 index == 1。index > 1 时留在原列的牌至少可能是一张还没翻开的
--   背面牌 —— 那才是真正的机会。
function M.findMove(g)
  return scan(g, false)
end

-- 同一牌桌上的【全部】合法走法，按分数从高到低。
--
-- 列表包含所有候选，包括"翻不开牌、只是把牌挪个位置"的废手，
-- 以及 -500 的"上一步的逆操作"（它只是沉到末尾，不会被过滤）。
-- 这是刻意的：提示只负责排序，不替玩家过滤选项。
--
-- 返回的永远是 table（没有走法时是空表，不是 nil），
-- 这样调用方可以无条件写 #list。
function M.findMoves(g)
  return scan(g, true)
end

-- 三档状态，返回 status, move（move 只有 "moves" 时非 nil）：
--   "moves"  还有可走的候选（上一步的逆操作不算 —— 走了等于没走）
--   "deal"   没有候选，但可以补牌
--   "stuck"  既没候选，也补不了牌
--
-- M29：**去掉了 "stall" 档**。它原来的定义是"有牌可动，但一手都不能翻牌/收组"，
-- 那只是 1-ply 的静态判断：不能证明死局，也不该被当成"没救了"来显示。
-- 真实的残局里，quiet move 可以把牌凑到一起、几步后收组或翻牌
-- （用户 seed=3238322181 第 37 步那个残局，优化后的 deadend 搜出了 win）。
-- 所以候选照常给出、照常高亮；"这局赢不了"只在 deadend 真正证明后由 playing 显示。
--
-- hasProgress 单独回答"有没有一手能立刻翻牌或收组"，只用来决定
-- 要不要在后台起死局证明任务，不参与提示文案。
function M.hasProgress(g, list)
  local l = list
  if not l then l = M.findMoves(g) end
  for i = 1, #l do
    local m = l[i]
    if not m.reverse and (m.flips or m.collects) then return true end
  end
  return false
end

-- list 可选：由 M.findMoves(g) 得到、且必须来自同一个 g。
-- 传了就不重复扫描（requestHint 已经拿到整张表了）。
--
-- reverse 拿了 -500，必定排在尾部；它不算"可走的候选"（走了等于没走）。
-- ⚠ 必须先判 total > 0 再取 l[1].reverse / 取模：空表会拿 nil。
function M.status(g, list)
  local l = list
  if not l then l = M.findMoves(g) end

  local total = #l
  while total > 0 and l[total].reverse do
    total = total - 1
  end

  if total > 0 then return "moves", l[1] end
  if game.canDealFromStock(g) then return "deal", nil end
  return "stuck", nil
end

return M
