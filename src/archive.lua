-- src/archive.lua —— 已结束战局的归档（纯逻辑，不引用 love）
--
-- 【它存什么】只存"重放一局所需的最小信息"：
--   seed + difficulty（决定开局那 104 张）+ 动作序列（决定之后怎么走）
--   + 结果 / 分数 / 步数 / 时间（给列表显示）。
--
-- 【为什么不存整份牌桌】那是 104 张牌的深拷贝，一局几十 KB；
--   而 (seed, difficulty) + log 已经能逐张重放出同一局 —— 和 M23 的复盘是同一套原理。
--   一局约 1–3KB，20 局几十 KB。
--
-- 【格式】第一行 v=1，之后每局用一行 `---` 开头：
--     v=1
--     ---
--     seed=3141592653
--     diff=4
--     result=won
--     score=1204
--     moves=96
--     t=1765000000
--     log=m,3,5,7;d;m,1,2,1
--
-- 【宽容】归档是辅助功能，不是牌局本身：某一条读不懂就跳过它，保留其余。
--   （save.txt 是"全有或全无"，这里正好相反。）
--
-- 兼容红线：只用 Lua 5.1 与 5.5 都有的写法。

local const = require("const")
local game  = require("src.game")     -- 复盘重建要 game.new / replayStates

local M = {}

M.FILE    = "archive.txt"
M.VERSION = 1
M.MAX     = 20          -- 只留最近 20 局；新的插到最前，老的挤掉

local SEED_LIMIT = 9e15

local function isInt(n)
  return type(n) == "number" and n == math.floor(n)
end

-- ===== 校验 =====

function M.valid(entry)
  if type(entry) ~= "table" then return false end

  if not isInt(entry.seed) or entry.seed < 0 or entry.seed > SEED_LIMIT then
    return false
  end

  local d = entry.difficulty
  if d ~= 1 and d ~= 2 and d ~= 4 then return false end

  if entry.result ~= "won" and entry.result ~= "lost" then return false end
  if not isInt(entry.score) then return false end
  if not isInt(entry.moves) or entry.moves < 0 then return false end
  if not isInt(entry.t) or entry.t < 0 then return false end

  if type(entry.log) ~= "table" or #entry.log ~= entry.moves then return false end

  for i = 1, #entry.log do
    local a = entry.log[i]
    if type(a) ~= "table" then return false end

    if a.kind == "deal" then
      -- 补一轮不需要额外字段
    elseif a.kind == "move" then
      if not (isInt(a.from) and isInt(a.index) and isInt(a.to)) then return false end
      if a.from < 1 or a.from > const.COLS or a.to < 1 or a.to > const.COLS then
        return false
      end
      if a.index < 1 then return false end
    else
      return false
    end
  end

  return true
end

-- ===== 编码 =====

local function encodeAction(a)
  if a.kind == "deal" then return "d" end
  if a.kind == "move" then
    return string.format("m,%d,%d,%d", a.from, a.index, a.to)
  end
  return nil
end

function M.encode(entries)
  if type(entries) ~= "table" then return nil end

  local out = { "v=" .. M.VERSION }

  for _, e in ipairs(entries) do
    if M.valid(e) then
      local parts, ok = {}, true
      for i = 1, #e.log do
        local code = encodeAction(e.log[i])
        if not code then
          ok = false
          break
        end
        parts[#parts + 1] = code
      end

      if ok then
        out[#out + 1] = "---"
        out[#out + 1] = "seed="   .. string.format("%d", e.seed)
        out[#out + 1] = "diff="   .. string.format("%d", e.difficulty)
        out[#out + 1] = "result=" .. e.result
        out[#out + 1] = "score="  .. string.format("%d", e.score)
        out[#out + 1] = "moves="  .. string.format("%d", e.moves)
        out[#out + 1] = "t="      .. string.format("%d", e.t)
        out[#out + 1] = "log="    .. table.concat(parts, ";")
      end
    end
  end

  return table.concat(out, "\n") .. "\n"
end

-- ===== 解码 =====

local function decodeLog(str)
  local out = {}
  if type(str) ~= "string" or str == "" then return out end

  for part in string.gmatch(str, "[^;]+") do
    local from, index, to = string.match(part, "^m,(%d+),(%d+),(%d+)$")
    if from then
      out[#out + 1] = {
        kind  = "move",
        from  = tonumber(from),
        index = tonumber(index),
        to    = tonumber(to),
      }
    elseif part == "d" then
      out[#out + 1] = { kind = "deal" }
    else
      return nil            -- 认不出的动作 → 整条作废
    end
  end
  return out
end

local function buildEntry(f)
  local e = {
    seed       = tonumber(f.seed),
    difficulty = tonumber(f.diff),
    result     = f.result,
    score      = tonumber(f.score),
    moves      = tonumber(f.moves),
    t          = tonumber(f.t),
  }
  e.log = decodeLog(f.log)

  if not M.valid(e) then return nil end
  return e
end

-- 文本 -> 条目数组（可能为空）。坏条目跳过，好条目保留。
function M.decode(text)
  local entries = {}
  if type(text) ~= "string" then return entries end

  local versionOK = false
  local cur       = nil

  local function flush()
    if cur then
      local e = buildEntry(cur)
      if e then entries[#entries + 1] = e end
      cur = nil
    end
  end

  for line in string.gmatch(text, "[^\r\n]+") do
    local body = string.gsub(line, "#.*$", "")

    if string.match(body, "^%s*%-%-%-%s*$") then
      flush()
      cur = {}
    else
      local k, v = string.match(body, "^%s*([%w_]+)%s*=%s*(.-)%s*$")
      if k then
        if cur then
          cur[k] = v
        elseif k == "v" then
          versionOK = (tonumber(v) == M.VERSION)
        end
      end
    end
  end
  flush()

  if not versionOK then return {} end

  while #entries > M.MAX do table.remove(entries) end
  return entries
end

-- ===== 落盘 =====

function M.load(store)
  if not store or not store.read then return {} end
  local ok, text = pcall(store.read)
  if not ok or type(text) ~= "string" then return {} end
  return M.decode(text)
end

function M.save(entries, store)
  if not store or not store.write then return false end
  local text = M.encode(entries)
  if not text then return false end
  return (pcall(store.write, text)) and true or false
end

-- 新条目插到最前（列表按时间倒序），超过上限挤掉最老的。
function M.add(entries, entry)
  if type(entries) ~= "table" or not M.valid(entry) then return false end
  table.insert(entries, 1, entry)
  while #entries > M.MAX do table.remove(entries) end
  return true
end

-- ===== 从一局生成条目 / 从条目重放 =====

-- 只截"已经走到"的那段（logCursor），和存档同理：重做的未来不属于这一局。
function M.entryFromGame(g, result, now)
  if not (g and g.log) then return nil end

  local n = g.logCursor or 0
  if n <= 0 or n > #g.log or (g.moves or -1) ~= n then return nil end

  local log = {}
  for i = 1, n do
    local a = g.log[i]
    log[i] = (a.kind == "deal")
      and { kind = "deal" }
      or  { kind = "move", from = a.from, index = a.index, to = a.to }
  end

  local e = {
    seed       = g.seed,
    difficulty = g.difficulty,
    result     = result,
    score      = g.score,
    moves      = g.moves,
    t          = now or 0,
    log        = log,
  }

  if not M.valid(e) then return nil end
  return e
end

-- 从条目重放出复盘所需的 states（下标 0 = 开局）。
-- 这里用 skipCheck：条目里的"live 牌桌"并不存在，重放的终局就是它。
function M.states(entry, ctx)
  if not M.valid(entry) then return {}, 0 end
  if not (ctx and ctx.newRng) then return {}, 0 end

  local g = game.new(entry.difficulty, ctx.newRng(entry.seed), entry.seed)
  g.log       = entry.log
  g.logCursor = #entry.log

  return game.replayStates(g, true)
end

return M
