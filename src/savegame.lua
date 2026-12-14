-- src/savegame.lua —— 当前这一局的自动存档（纯逻辑，不引用 love）
--
-- 【要解决的事】
--   退出 / 崩溃 / 强退，这一局就没了：settings.txt 只记难度和战绩，不记牌桌。
--   这里把"正在进行的那一局"也落盘，每变一次牌桌就整份覆盖写一遍。
--
-- 【为什么存整份牌桌，而不是"种子 + 操作日志"】
--   操作日志要求每一步的语义永远不变（改了规则、加了新动作、换了收组顺序，
--   旧日志就重放不出来），而且恢复时要在启动阶段跑一遍全部逻辑。
--   整份牌桌约 640 字节，直接读回来最稳，也不怕规则以后被改。
--
-- 【为什么还要存 seed】
--   认输面板的 "Restart this deal" 要回到这一局的开局。开局不必落盘：
--   game.new(difficulty, newRng(seed), seed) 发出来的就是同一副牌。
--   ⚠ 这依赖洗牌算法不变 —— tests/savegame_smoke.lua 里有一条断言盯着它，
--     哪天 deck.lua 改了洗牌，那条会立刻变红，而不是让玩家的 "Restart" 悄悄换成别的牌。
--
-- 【格式】和 settings.txt 一样是 key=value 行，牌 4 字符一张：
--     v=1
--     seed=3141592653
--     diff=4
--     score=498
--     moves=7
--     found=2,1,0,0          -- S,H,D,C
--     t1=s13us12us11d...     -- s/h/d/c + 两位点数 + u(朝上)/d(朝下)
--     stock=h05dh04d...
--     log=m,3,5,7;d;m,1,2,1  -- 棋谱（M23，可选）：从开局重放这一局
--   104 张 = 416 字符，整份约 640 字节；棋谱每步约 8 字符。
--
-- 【宽容 vs 严格】
--   settings.txt 的原则是"认不出的字段退回默认值"，因为它只影响显示和战绩。
--   这里不能那样：牌桌只要错一张，那局就废了（牌重复、少一张、列里凭空多张）。
--   所以 decode 是【全有或全无】：任何一处不合法就返回 nil，等价于"没有存档"。
--   最后一道关是"整副牌一张不差"：拿 deck.buildDeck(difficulty) 的计数表核对，
--   再扣掉已经收进 foundation 的那些张。手改坏的文件进不来。
--
-- 兼容红线：只用 Lua 5.1 与 5.5 都有的写法。

local const = require("const")
local card  = require("src.card")
local deck  = require("src.deck")

local M = {}

M.FILE    = "save.txt"
M.VERSION = 1

-- 每张牌固定 4 字符：花色 + 两位点数 + 朝上/朝下。
-- 为什么不压成 2 字符：解析要按固定宽度切，宽度越短越容易"切错一位还看着像对的"；
-- 4 字符里点数是零填充的两位，"s1..." 这种少一位的错误一眼能看出来。
local CARD_W = 4

local SUIT_CODE = { spades = "s", hearts = "h", diamonds = "d", clubs = "c" }
local CODE_SUIT = { s = "spades", h = "hearts", d = "diamonds", c = "clubs" }

-- 种子只用于 newRng(seed)。LÖVE 单参 newRandomGenerator 精确到 2^53，
-- 留一点余量当上界；超出这个值的 seed 是坏档（而不是"能跑就行"）。
local SEED_LIMIT = 9e15

-- ===== 编码 =====

local function isInt(n)
  return type(n) == "number" and n == math.floor(n)
end

-- 一张牌 -> "s13u"。花色 / 点数 / 翻面任何一处不合法就返回 nil。
local function cardCode(c)
  if type(c) ~= "table" then return nil end
  local s = SUIT_CODE[c.suit]
  local r = c.rank
  if not s or not isInt(r) or r < 1 or r > 13 then return nil end
  return string.format("%s%02d%s", s, r, c.faceUp and "u" or "d")
end

local function encodePile(pile)
  if type(pile) ~= "table" then return nil end
  local parts = {}
  for i = 1, #pile do
    local code = cardCode(pile[i])
    if not code then return nil end
    parts[#parts + 1] = code
  end
  return table.concat(parts)
end

local function encodeFound(f)
  return string.format("%d,%d,%d,%d",
    math.floor(f.spades or 0), math.floor(f.hearts or 0),
    math.floor(f.diamonds or 0), math.floor(f.clubs or 0))
end

-- 一步动作 -> "m,3,5,7"（从哪列第几张搬到哪列）或 "d"（补一轮）。
-- 棋谱（M23）：复盘靠从开局重放它，所以只记"怎么走"，不记每步的牌桌。
-- count 不用存 —— 搬牌永远是从 index 搬到列尾，重放时算得出来。
local function actionCode(a)
  if type(a) ~= "table" then return nil end
  if a.kind == "deal" then return "d" end
  if a.kind ~= "move" then return nil end

  local from, index, to = a.from, a.index, a.to
  if not (isInt(from) and isInt(index) and isInt(to)) then return nil end
  if from < 1 or from > const.COLS or to < 1 or to > const.COLS or index < 1 then
    return nil
  end
  return string.format("m,%d,%d,%d", from, index, to)
end

-- 牌局 -> 文本。没有种子 / 缺牌桌结构时返回 nil（调用方据此跳过这次写盘）。
function M.encode(g)
  if type(g) ~= "table" then return nil end
  if type(g.tableau) ~= "table" or type(g.stock) ~= "table" then return nil end
  if type(g.foundations) ~= "table" then return nil end
  -- 没有 seed 的局恢复不了 "Restart this deal"（见文件头），干脆不存，免得存一份残档
  if not isInt(g.seed) then return nil end

  local lines = { "v=" .. M.VERSION }
  local function add(k, v) lines[#lines + 1] = k .. "=" .. v end

  add("seed",  string.format("%d", g.seed))
  add("diff",  string.format("%d", math.floor(g.difficulty or 0)))
  add("score", string.format("%d", math.floor(g.score or 0)))
  add("moves", string.format("%d", math.floor(g.moves or 0)))
  add("found", encodeFound(g.foundations))

  for i = 1, const.COLS do
    local s = encodePile(g.tableau[i] or {})
    if not s then return nil end
    add("t" .. i, s)
  end

  local ss = encodePile(g.stock)
  if not ss then return nil end
  add("stock", ss)

  -- 棋谱（M23，可选）：只存"已经走到"的那段（logCursor），重做栈里的未来不存 ——
  -- 存档描述的是当前这一局，不是一条还能往前的分支。
  -- 条数必须和 moves 对得上（每个动作恰好一步），对不上说明内存状态本身不完整，宁可不写。
  local n = g.logCursor or 0
  if g.log and n > 0 and n <= #g.log and n == (g.moves or -1) then
    local parts, ok = {}, true
    for i = 1, n do
      local code = actionCode(g.log[i])
      if not code then
        ok = false
        break
      end
      parts[#parts + 1] = code
    end
    if ok then add("log", table.concat(parts, ";")) end
  end

  return table.concat(lines, "\n") .. "\n"
end

-- ===== 解码 =====

local function decodePile(str)
  if type(str) ~= "string" then return nil end
  if #str % CARD_W ~= 0 then return nil end

  local out = {}
  for i = 1, #str, CARD_W do
    local suit = CODE_SUIT[string.sub(str, i, i)]
    local rank = tonumber(string.sub(str, i + 1, i + 2))
    local face = string.sub(str, i + 3, i + 3)

    if not suit or not rank or rank < 1 or rank > 13 then return nil end
    if face ~= "u" and face ~= "d" then return nil end

    -- 点数必须是两位（"s5u" 这种少写一位的不能当成 5 收下：
    -- 那说明整串的 4 字符节奏已经歪了，后面的牌会全部读错位）
    if string.sub(str, i + 1, i + 2) ~= string.format("%02d", rank) then return nil end

    out[#out + 1] = { suit = suit, rank = rank, faceUp = face == "u" }
  end
  return out
end

-- 整副牌一张不差：按难度应有的计数表核对，扣掉已收进 foundation 的。
--
-- 这是整个文件里最值钱的一段：它把"牌重复 / 少一张 / 多出一张 / 手改了点数"
-- 一并挡住。没有它，一个错字就能让游戏进入一副不存在的牌局。
local function deckMatches(st)
  local ok, built = pcall(deck.buildDeck, st.difficulty)
  if not ok or type(built) ~= "table" then return false end

  local expect = {}
  for _, c in ipairs(built) do
    local k = c.suit .. "#" .. c.rank
    expect[k] = (expect[k] or 0) + 1
  end

  -- 收进 foundation 的一组 = 该花色 K..A 全部 13 张离场
  for _, suit in ipairs(card.SUITS) do
    local n = st.foundations[suit]
    for rank = 1, 13 do
      local k = suit .. "#" .. rank
      local left = (expect[k] or 0) - n
      if left < 0 then return false end          -- 手改成 "1 花色但收了 3 组红桃"
      expect[k] = left
    end
  end

  local actual = {}
  local function count(c)
    local k = c.suit .. "#" .. c.rank
    actual[k] = (actual[k] or 0) + 1
  end

  for i = 1, const.COLS do
    local col = st.tableau[i]
    for k = 1, #col do count(col[k]) end
  end
  for k = 1, #st.stock do count(st.stock[k]) end

  for k, n in pairs(actual) do
    if (expect[k] or 0) ~= n then return false end
  end
  for k, n in pairs(expect) do
    if n > 0 and (actual[k] or 0) ~= n then return false end
  end

  return true
end

-- 结构校验。任何一条不过 = 坏档 = 没有存档。
local function validate(st)
  if type(st) ~= "table" then return false end

  if st.difficulty ~= 1 and st.difficulty ~= 2 and st.difficulty ~= 4 then return false end
  if not isInt(st.seed) or st.seed < 0 or st.seed > SEED_LIMIT then return false end

  if not isInt(st.score) or st.score < 0 then return false end
  if not isInt(st.moves) or st.moves < 0 then return false end

  -- 每种花色能收几组，上限是"这个难度里它有几副牌"：
  --   1 花色 → 黑桃能收 8 组；4 花色 → 每种 2 组。
  -- 写死 2 会把 1 花色的正常残局判成坏档（它一收就是 3 组以上）。
  local okPlan, plan = pcall(deck.suitPlan, st.difficulty)
  if not okPlan or type(plan) ~= "table" then return false end
  local cap = {}
  for _, entry in ipairs(plan) do cap[entry.suit] = entry.copies end

  local total = 0
  for _, suit in ipairs(card.SUITS) do
    local n = st.foundations[suit]
    if not isInt(n) or n < 0 then return false end
    if n > (cap[suit] or 0) then return false end
    total = total + n
  end
  if total > const.FOUND_COUNT then return false end

  if type(st.tableau) ~= "table" then return false end
  for i = 1, const.COLS do
    local col = st.tableau[i]
    if type(col) ~= "table" then return false end
    -- 翻开的牌必须都在列尾。真实牌桌永远满足（rules 只在列尾翻牌），
    -- 出现"背面牌压在翻开牌上"只可能是文件被改坏了。
    local seenUp = false
    for k = 1, #col do
      local c = col[k]
      if type(c) ~= "table" or not c.suit then return false end
      if c.faceUp then
        seenUp = true
      elseif seenUp then
        return false
      end
    end
  end

  if type(st.stock) ~= "table" then return false end

  return deckMatches(st)
end

-- 文本 -> 牌局状态。坏档返回 nil（不是抛错、也不是半成品）。
function M.decode(text)
  if type(text) ~= "string" then return nil end

  local st     = { tableau = {}, stock = {}, foundations = {} }
  local found  = nil
  local seeded = false
  local versioned = false

  for line in string.gmatch(text, "[^\r\n]+") do
    local body = string.gsub(line, "#.*$", "")       -- 允许行尾注释，手看时方便
    local k, v = string.match(body, "^%s*([%w_]+)%s*=%s*(.-)%s*$")
    if k and v then
      if k == "v" then
        -- 版本不对就不认：宁可认为"没有存档"，也不要用错格式去猜
        if tonumber(v) ~= M.VERSION then return nil end
        versioned = true
      elseif k == "seed" then
        st.seed = tonumber(v)
        seeded  = true
      elseif k == "diff" then
        st.difficulty = tonumber(v)
      elseif k == "score" then
        st.score = tonumber(v)
      elseif k == "moves" then
        st.moves = tonumber(v)
      elseif k == "found" then
        local a, b, c, d = string.match(v,
          "^(%d+)%s*,%s*(%d+)%s*,%s*(%d+)%s*,%s*(%d+)$")
        if not a then return nil end
        found = { tonumber(a), tonumber(b), tonumber(c), tonumber(d) }
      elseif k == "stock" then
        local pile = decodePile(v)
        if not pile then return nil end
        st.stock = pile
      elseif k == "log" then
        -- 棋谱是【可选且宽容】的：认不出就丢掉它，牌桌照样接受。
        -- 和牌桌的"全有或全无"正好相反 —— 复盘没了只是少个功能，牌局坏了才是灾难。
        local entries, okLog = {}, true
        if v ~= "" then
          for part in string.gmatch(v, "[^;]+") do
            local from, index, to = string.match(part, "^m,(%d+),(%d+),(%d+)$")
            if from then
              local f, idx, t = tonumber(from), tonumber(index), tonumber(to)
              if f < 1 or f > const.COLS or t < 1 or t > const.COLS or idx < 1 then
                okLog = false
              else
                entries[#entries + 1] = { kind = "move", from = f, index = idx, to = t }
              end
            elseif part == "d" then
              entries[#entries + 1] = { kind = "deal" }
            else
              okLog = false
            end
          end
        end
        if okLog then st.log = entries end
      elseif string.match(k, "^t%d+$") then
        local i = tonumber(string.sub(k, 2))
        if not i or i < 1 or i > const.COLS then return nil end
        if st.tableau[i] then return nil end          -- 同一列写了两遍
        local pile = decodePile(v)
        if not pile then return nil end
        st.tableau[i] = pile
      end
      -- 不认识的键忽略：以后加字段时，旧版本写出的文件还不至于是坏的
    end
  end

  if not versioned then return nil end
  if not seeded then return nil end
  if not found then return nil end
  if not st.difficulty or not st.score or not st.moves then return nil end

  -- t1..t10 一个都不能缺（空列写成 "t5=" 是合法的，但不是不写）
  for i = 1, const.COLS do
    if not st.tableau[i] then return nil end
  end

  st.foundations = {
    spades   = found[1],
    hearts   = found[2],
    diamonds = found[3],
    clubs    = found[4],
  }

  if not validate(st) then return nil end

  -- 棋谱校验：条数必须等于 moves（每个动作恰好一步）。
  -- 对不上就丢掉棋谱 —— 牌桌本身仍然有效，只是这一局没有复盘可看。
  if st.log and #st.log ~= st.moves then st.log = nil end

  return st
end

-- ===== 落盘 =====
--
-- 和 persist.lua 同款：本文件不认识 love，真正读写由调用方注入 store：
--   store = { read = fn() -> string|nil, write = fn(s), remove = fn() }

function M.load(store)
  if not store or not store.read then return nil end
  local ok, text = pcall(store.read)
  if not ok or type(text) ~= "string" then return nil end
  return M.decode(text)
end

-- 写一份已经编码好的文本。返回 true/false，失败不抛错（写不进去不该影响这一局）。
function M.write(text, store)
  if type(text) ~= "string" then return false end
  if not store or not store.write then return false end
  return (pcall(store.write, text)) and true or false
end

function M.save(g, store)
  return M.write(M.encode(g), store)
end

-- 清档（这局有结果了）。没有 remove 能力的 store 用"写空"兜底：
-- 空文件 decode 出来是 nil，效果一样。
function M.clear(store)
  if not store then return false end
  if store.remove then
    return (pcall(store.remove)) and true or false
  end
  return M.write("", store)
end

return M
