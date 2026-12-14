-- tests/archive_smoke.lua —— M24「归档」的编码 / 校验 / 重放（终端验证，不需要 LÖVE）
--
-- 用法（必须在项目根目录运行）：
--   /opt/homebrew/bin/lua tests/archive_smoke.lua
--
-- 归档的原则和 save.txt 相反：**坏条目跳过，好条目保留**。
-- 所以这里既要验"能原样读回"，也要验"一条写坏的不会连累别的"。

local scriptPath = (arg and arg[0]) or ""
local root = string.match(scriptPath, "^(.*)/tests/[^/]*$")
if root and #root > 0 then
  package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
end

local const   = require("const")
local archive = require("src.archive")
local game    = require("src.game")
local hint    = require("src.hint")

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

local function makeRng(seed)
  local s = seed
  return function(n)
    s = (s * 1103515245 + 12345) % 2147483648
    return (s % n) + 1
  end
end

local function newGame(diff, seed)
  return game.new(diff, makeRng(seed), seed)
end

local function cardSig(c)
  return c.suit .. c.rank .. (c.faceUp and "+" or "-")
end

local function sig(g)
  local parts = {}
  for i = 1, const.COLS do
    local t = {}
    for _, c in ipairs(g.tableau[i]) do t[#t + 1] = cardSig(c) end
    parts[#parts + 1] = table.concat(t, ",")
  end
  local s = {}
  for _, c in ipairs(g.stock) do s[#s + 1] = cardSig(c) end
  parts[#parts + 1] = table.concat(s, ",")
  parts[#parts + 1] = string.format("%d/%d/%d/%d",
    g.foundations.spades, g.foundations.hearts,
    g.foundations.diamonds, g.foundations.clubs)
  parts[#parts + 1] = string.format("%d/%d", g.moves, g.score)
  return table.concat(parts, "|")
end

local function fakeStore(initial)
  local store = { text = initial, writes = 0 }
  store.read  = function() return store.text end
  store.write = function(s) store.text = s; store.writes = store.writes + 1; return true end
  return store
end

-- ===== 1. 从牌局生成条目 =====
section("1. entryFromGame：只截已经走到的那段")

local g1 = newGame(4, 3141592653)
check("空局不生成条目", archive.entryFromGame(g1, "lost", 123) == nil)

game.dealFromStock(g1)
local e1 = archive.entryFromGame(g1, "lost", 123)
check("走一步就能生成条目", e1 ~= nil)
check("条目带 seed / 难度 / 结果",
  e1 and e1.seed == 3141592653 and e1.difficulty == 4 and e1.result == "lost")
check("条目带步数 / 时间", e1 and e1.moves == 1 and e1.t == 123)
check("条目日志条数 == 步数", e1 and #e1.log == 1 and e1.log[1].kind == "deal")
check("条目通过校验", e1 and archive.valid(e1) == true)

-- 撤销之后只存"已经走到"的那段
local g2 = newGame(4, 99)
game.dealFromStock(g2)
local m2 = hint.findMove(g2)
if m2 then game.tryMove(g2, m2.from, m2.index, m2.to) end
game.undo(g2)

local e2 = archive.entryFromGame(g2, "lost", 1)
check("撤销之后条目只截到游标", e2 ~= nil and e2.moves == 1 and #e2.log == 1)
check("游标之后的重做动作没被存", e2 and e2.log[1].kind == "deal")

-- 有 moves 但棋谱丢了（旧档）：不生成
local g3 = newGame(4, 5)
game.dealFromStock(g3)
g3.log, g3.logCursor = {}, 0
check("没有棋谱时不生成条目", archive.entryFromGame(g3, "lost", 0) == nil)

-- ===== 2. 上限 =====
section("2. 最多 20 条：新的插到最前，老的挤掉")

local list = {}
for i = 1, 25 do
  local e = {
    seed = i, difficulty = 4, result = "won",
    score = 500, moves = 1, t = i,
    log = { { kind = "deal" } },
  }
  check("第 " .. i .. " 条加得进", archive.add(list, e) == true)
end
check("列表被截到 20 条", #list == archive.MAX and archive.MAX == 20)
check("最新的一条在最前", list[1].seed == 25)
check("最老的一条被挤掉", list[#list].seed == 6)
check("非法条目加不进", archive.add(list, { seed = 1 }) == false)

-- ===== 3. 编码 / 解码往返 =====
section("3. encode / decode：字段与日志都要原样回来")

local text = archive.encode(list)
check("能编码", type(text) == "string" and #text > 0)
check("第一行是版本", string.match(text, "^v=1\n") ~= nil)

local back = archive.decode(text)
check("读回 20 条", #back == archive.MAX)
check("最新一条仍在最前", back[1].seed == 25)
check("结果保住", back[1].result == "won")
check("时间保住", back[1].t == 25)
check("日志保住", #back[1].log == 1 and back[1].log[1].kind == "deal")
check("读回的条目仍合法", archive.valid(back[1]) == true)

-- ===== 4. 坏条目宽容 =====
section("4. 坏条目跳过，好条目保留")

local mixed =
  "v=1\n" ..
  "---\nseed=1\ndiff=4\nresult=won\nscore=500\nmoves=2\nt=1\nlog=d\n" ..
  "---\nseed=2\ndiff=4\nresult=lost\nscore=400\nmoves=1\nt=2\nlog=d\n"
local dec = archive.decode(mixed)
check("条数对不上 moves 的那条被跳过", #dec == 1)
check("好的那条还在", dec[1] and dec[1].seed == 2)

local junk =
  "v=1\n---\nseed=3\ndiff=4\nresult=lost\nscore=400\nmoves=1\nt=3\nlog=x\n"
check("认不出的动作 → 整条丢", #archive.decode(junk) == 0)

local wrongVersion =
  "v=9\n---\nseed=2\ndiff=4\nresult=lost\nscore=400\nmoves=1\nt=2\nlog=d\n"
check("版本不对 → 整份当空", #archive.decode(wrongVersion) == 0)

check("空文本 → 空列表", #archive.decode("") == 0)
check("nil → 空列表", #archive.decode(nil) == 0)

-- ===== 5. 落盘 =====
section("5. load / save：和 save.txt 同一套 store 注入")

local store = fakeStore(nil)
check("空 store 读不到归档", #archive.load(store) == 0)
check("save 成功", archive.save(back, store) == true)
check("save 写了一次", store.writes == 1)
check("load 读回 20 条", #archive.load(store) == archive.MAX)
check("没有 store 时 load 返回空表", #archive.load(nil) == 0)
check("没有 store 时 save 返回 false", archive.save(back, nil) == false)

-- ===== 6. 从条目重放 =====
section("6. states：从 seed + log 重放出同一局")

local g6 = newGame(4, 4242)
game.dealFromStock(g6)
local m6 = hint.findMove(g6)
if m6 then game.tryMove(g6, m6.from, m6.index, m6.to) end

local e6 = archive.entryFromGame(g6, "lost", 7)
check("真实牌局能生成条目", e6 ~= nil)

local states, n = archive.states(e6, { newRng = makeRng })
check("重放步数 == 条目步数", n == e6.moves)
check("第 0 步与开局一致", sig(states[0]) == sig(g6.initial))
check("终局与原局完全一致", sig(states[n]) == sig(g6))

local movesOK = true
for i = 0, n do
  if not states[i] or states[i].moves ~= i then movesOK = false end
end
check("每一步的 moves 等于步号", movesOK)

local _, nBad = archive.states({ seed = 1 }, { newRng = makeRng })
check("非法条目不重放", nBad == 0)
local _, nNoRng = archive.states(e6, {})
check("没有 newRng 时不重放", nNoRng == 0)

-- 汇总
print("")
print(string.rep("=", 62))
print(string.format("RESULT: %d passed, %d failed", passed, failed))
print(string.rep("=", 62))

if failed > 0 then os.exit(1) end
