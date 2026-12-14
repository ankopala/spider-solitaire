-- tests/savegame_smoke.lua —— M21「自动存档」的编码、校验与恢复（终端验证，不需要 LÖVE）
--
-- 用法（必须在项目根目录运行）：
--   /opt/homebrew/bin/lua tests/savegame_smoke.lua
--
-- 本文件的重点不是"能存能读"，而是【坏档进不来】：
-- 存档是玩家唯一会手动打开看的文件，一个错字必须变成"没有存档"，
-- 而不是一副牌重复、少一张、凭空多一张的牌桌。
--
-- 兼容红线：只用 Lua 5.1 与 5.5 都有的写法。

local scriptPath = (arg and arg[0]) or ""
local root = string.match(scriptPath, "^(.*)/tests/[^/]*$")
if root and #root > 0 then
  package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
end

local const    = require("const")
local game     = require("src.game")
local savegame = require("src.savegame")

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

-- ===== 工具 =====

-- 可复现的假随机源（和 states_smoke 同一套 LCG）
local function makeRng(s)
  local x = s
  return function(n)
    x = (x * 1103515245 + 12345) % 2147483648
    return (x % n) + 1
  end
end

local function newGame(diff, seed)
  return game.new(diff, makeRng(seed), seed)
end

-- 内存里的"假文件"：和 main.lua 里的 saveStore 形状完全一样
local function fakeStore(initial)
  local store = { text = initial, writes = 0, removes = 0 }
  store.read   = function() return store.text end
  store.write  = function(s) store.text = s; store.writes  = store.writes + 1; return true end
  store.remove = function() store.text = nil; store.removes = store.removes + 1; return true end
  return store
end

local function samePile(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  if #a ~= #b then return false end
  for i = 1, #a do
    local x, y = a[i], b[i]
    if x.suit ~= y.suit or x.rank ~= y.rank or x.faceUp ~= y.faceUp then return false end
  end
  return true
end

local function sameBoard(g1, g2)
  for i = 1, const.COLS do
    if not samePile(g1.tableau[i], g2.tableau[i]) then return false end
  end
  if not samePile(g1.stock, g2.stock) then return false end
  return g1.foundations.spades   == g2.foundations.spades
     and g1.foundations.hearts   == g2.foundations.hearts
     and g1.foundations.diamonds == g2.foundations.diamonds
     and g1.foundations.clubs    == g2.foundations.clubs
end

-- 文本手术：改一行 / 删一行 / 取一行
local function getLine(text, key)
  for line in string.gmatch(text, "[^\r\n]+") do
    local k, v = string.match(line, "^([%w_]+)=(.*)$")
    if k == key then return v end
  end
end

local function setLine(text, key, value)
  local out, hit = {}, false
  for line in string.gmatch(text, "[^\r\n]+") do
    local k = string.match(line, "^([%w_]+)=")
    if k == key then
      out[#out + 1] = key .. "=" .. value
      hit = true
    else
      out[#out + 1] = line
    end
  end
  if not hit then out[#out + 1] = key .. "=" .. value end
  return table.concat(out, "\n") .. "\n"
end

local function dropLine(text, key)
  local out = {}
  for line in string.gmatch(text, "[^\r\n]+") do
    if string.match(line, "^([%w_]+)=") ~= key then out[#out + 1] = line end
  end
  return table.concat(out, "\n") .. "\n"
end

-- ===== 样本牌局 =====
local SEED = 3141592653
local g4   = newGame(4, SEED)
local text = savegame.encode(g4)

-- ===== 1. 编码 =====
section("1. encode：行结构 / 每张牌 4 字符 / 全副 104 张")

check("新局能编码", type(text) == "string" and #text > 0)
check("第一行是版本号 v=1", string.match(text, "^v=1\n") ~= nil)
check("写了种子", getLine(text, "seed") == tostring(SEED))
check("写了难度", getLine(text, "diff") == "4")
check("写了分数", getLine(text, "score") == tostring(const.SCORE_START))
check("写了步数", getLine(text, "moves") == "0")
check("写了 foundation 四格", getLine(text, "found") == "0,0,0,0")

local function cardCount(str)
  if type(str) ~= "string" then return 0 end
  return #str / 4
end

local total = cardCount(getLine(text, "stock"))
for i = 1, const.COLS do
  total = total + cardCount(getLine(text, "t" .. i))
end
check("牌桌 + stock 恰好 104 张", total == 104)

check("前三列各 6 张", cardCount(getLine(text, "t1")) == 6
  and cardCount(getLine(text, "t2")) == 6 and cardCount(getLine(text, "t3")) == 6)
check("后六列各 5 张", cardCount(getLine(text, "t5")) == 5
  and cardCount(getLine(text, "t7")) == 5 and cardCount(getLine(text, "t10")) == 5)
check("stock 剩 50 张", cardCount(getLine(text, "stock")) == 50)

-- 每列顶牌朝上、其余朝下（发牌规则，也是格式的第一条硬约束）
local t1 = getLine(text, "t1")
check("t1 第一张朝下", string.sub(t1, 4, 4) == "d")
check("t1 最后一张朝上", string.sub(t1, #t1, #t1) == "u")

-- 一行 17：v/seed/diff/score/moves/found + t1..t10 + stock
local lines = 0
for _ in string.gmatch(text, "[^\r\n]+") do lines = lines + 1 end
check("共 17 行", lines == 17)

-- ===== 2. 往返 =====
section("2. decode(encode(g))：牌桌上每张牌都要一模一样")

local st = savegame.decode(text)
check("自己的输出能被读回", st ~= nil)

-- 造一份"玩到一半"的牌局，别只测开局：
--   · 先补 24 张到列尾（朝上），stock 从 50 降到 26
--   · 再把黑桃一整组收进 foundation（13 张离场）
-- 手工拼而不是走真实操作，是因为这一段测的是序列化，不是规则。
local gMid = newGame(4, SEED)

for i = 1, 24 do
  local c = table.remove(gMid.stock)
  local col = ((i - 1) % const.COLS) + 1
  c.faceUp = true
  gMid.tableau[col][#gMid.tableau[col] + 1] = c
end

-- 收一组 = 该花色 K..A 各一张离场，所以按点数各删一张。
-- ⚠ 不能"随便删 13 张"：真实收组必然凑齐 K..A，随便删会让计数表里某个点数
--   少 2 张、另一个点数一张没少 —— 那就不是一副合法的牌桌了（校验也会拒收）。
local needRank = {}
for rank = 1, 13 do needRank[rank] = true end
local left = 13

local function takeSpades(pile)
  for k = #pile, 1, -1 do
    local c = pile[k]
    if left > 0 and c.suit == "spades" and needRank[c.rank] then
      needRank[c.rank] = false
      left = left - 1
      table.remove(pile, k)
    end
  end
end
for i = 1, const.COLS do takeSpades(gMid.tableau[i]) end
takeSpades(gMid.stock)

-- 删过牌的列，列尾可能留着一张背面牌 —— 真实里 rules 会把它翻开
for i = 1, const.COLS do
  local col = gMid.tableau[i]
  if #col > 0 then col[#col].faceUp = true end
end

gMid.score, gMid.moves = 431, 69
gMid.foundations = { spades = 1, hearts = 0, diamonds = 0, clubs = 0 }

local midText = savegame.encode(gMid)
local stMid   = savegame.decode(midText)
check("半局能往返", stMid ~= nil)
check("分数保留", stMid and stMid.score == 431)
check("步数保留", stMid and stMid.moves == 69)
check("种子保留", stMid and stMid.seed == SEED)
check("难度保留", stMid and stMid.difficulty == 4)
check("foundation 四格保留", stMid and stMid.foundations.spades == 1
  and stMid.foundations.hearts == 0 and stMid.foundations.diamonds == 0)
check("十列牌序逐张一致", stMid and sameBoard(gMid, stMid))
check("stock 顺序一致（顺序就是补牌顺序）",
  stMid and samePile(gMid.stock, stMid.stock))

-- 编解码幂等：同一状态两次编码必须字字相同（否则"有没有变化"的比较会永远不等）
check("再编码一次文本完全相同", savegame.encode(stMid) == midText)

-- ===== 3. 恢复：fromSave 与 restart =====
section("3. game.fromSave：接着玩，且 Restart 能回到真正的开局")

local g2 = game.fromSave(st, makeRng(SEED))
check("能恢复出一局", g2 ~= nil)
check("恢复后牌桌与存档一致", g2 and sameBoard(g2, st))
check("恢复后分数步数一致", g2 and g2.score == st.score and g2.moves == st.moves)
check("恢复后没有撤销历史（退出前的不带回来）",
  g2 and game.undoDepth(g2) == 0)
check("恢复后没有动画事件（不该再演一遍发牌）",
  g2 and #g2.events == 0)
check("恢复后难度来自存档而不是当前设置", g2 and g2.difficulty == 4)

-- ⚠ 这条是洗牌算法的守门员：恢复的局点 "Restart this deal" 必须回到
--   与当初同一副开局。谁改了 deck.shuffle，这条立刻红。
local gOrig = newGame(4, SEED)
local gBack = game.fromSave(savegame.decode(savegame.encode(gOrig)), makeRng(SEED))
game.restart(gBack)
check("Restart 回到这一局真正的开局（洗牌算法未变）",
  sameBoard(gBack, gOrig.initial))

-- 不同种子恢复出来的开局必须不同（别把"永远发同一副牌"当成通过）
local gOther = newGame(4, 12345)
check("换个种子开局就不同", not sameBoard(gOther.initial, gOrig.initial))

-- ===== 4. 坏档一律拒收 =====
section("4. 坏档：任何一处不合法都等于「没有存档」")

local function rejects(name, bad)
  check(name, savegame.decode(bad) == nil)
end

rejects("空文本", "")
rejects("只有空白", "  \n\n")
rejects("缺少版本号", dropLine(text, "v"))
rejects("版本号不是 1", setLine(text, "v", "2"))
rejects("缺少种子", dropLine(text, "seed"))
rejects("种子不是数字", setLine(text, "seed", "abc"))
rejects("种子是负数", setLine(text, "seed", "-5"))
rejects("缺少难度", dropLine(text, "diff"))
rejects("难度是 3", setLine(text, "diff", "3"))
rejects("缺少 foundation", dropLine(text, "found"))
rejects("foundation 少一格", setLine(text, "found", "0,0,0"))
rejects("foundation 超出 2", setLine(text, "found", "3,0,0,0"))
rejects("缺一列", dropLine(text, "t3"))
rejects("缺 stock", dropLine(text, "stock"))
rejects("列号越界", setLine(text, "t11", "s01u"))
rejects("同一列写了两遍", text .. "t1=" .. getLine(text, "t1") .. "\n")
rejects("某列长度不是 4 的倍数", setLine(text, "t3", getLine(text, "t3") .. "s"))
rejects("花色字母不认识", setLine(text, "t3", "x01u" .. string.sub(getLine(text, "t3"), 5)))
rejects("点数 00", setLine(text, "t3", "s00u" .. string.sub(getLine(text, "t3"), 5)))
rejects("点数 14", setLine(text, "t3", "s14u" .. string.sub(getLine(text, "t3"), 5)))
rejects("朝上标记不认识", setLine(text, "t3", "s01x" .. string.sub(getLine(text, "t3"), 5)))
rejects("点数只写一位（整串错位）",
  setLine(text, "t3", "s1u" .. string.sub(getLine(text, "t3"), 4)))

-- 少一张：把 stock 的最后 4 字符切掉 —— 整副牌变成 103 张
rejects("少一张牌", setLine(text, "stock",
  string.sub(getLine(text, "stock"), 1, #getLine(text, "stock") - 4)))

-- 多一张：把 t1 的一张复制到 stock 末尾
rejects("多一张重复牌", setLine(text, "stock",
  getLine(text, "stock") .. string.sub(getLine(text, "t1"), 1, 4)))

-- 背面牌压在翻开牌上：把 t1 第一张改成朝上（后面还有 4 张背面）
rejects("翻开牌上面又压了背面牌", setLine(text, "t1",
  "s01u" .. string.sub(getLine(text, "t1"), 5)))

-- 难度 1 却收了红桃：难度 1 只有黑桃，红桃组根本不存在
rejects("难度与 foundation 矛盾", setLine(setLine(text, "diff", "1"), "found", "0,1,0,0"))

rejects("分数是负数", setLine(text, "score", "-1"))
rejects("步数不是数字", setLine(text, "moves", "seven"))

-- 写到一半被 kill：最后一行只剩 "t7="
local half = string.match(text, "^(.*)\nt7=")
rejects("写到一半的半行", half and (half .. "\nt7=s01u\n") or "v=1\n")

-- ===== 5. 宽容与边界 =====
section("5. 能读的写法：CRLF / 注释 / 空格 / 未知键 / 空 stock")

local normalized = savegame.decode(text)
check("CRLF 换行也能读", savegame.decode((string.gsub(text, "\n", "\r\n"))) ~= nil)
check("行尾注释被忽略", savegame.decode(text .. "# a note\n") ~= nil)
check("键值两边带空格也能读",
  savegame.decode(setLine(text, "score", " 498 ")) ~= nil)
check("未知键被忽略（以后加字段，旧文件仍可读）",
  savegame.decode(text .. "futureField=42\n") ~= nil)

-- 补完全部五轮：stock 空，牌全在桌上（这才是真实里"补完牌"的样子）
local gEmptyStock = newGame(1, SEED)
local n = 0
while #gEmptyStock.stock > 0 do
  local c = table.remove(gEmptyStock.stock)
  n = n + 1
  c.faceUp = true
  local col = ((n - 1) % const.COLS) + 1
  gEmptyStock.tableau[col][#gEmptyStock.tableau[col] + 1] = c
end
local stNoStock = savegame.decode(savegame.encode(gEmptyStock))
check("空 stock 是合法的（牌都补完了）", stNoStock ~= nil)
check("空 stock 读回来还是空的", stNoStock and #stNoStock.stock == 0)
check("牌全在桌上时一张不少", stNoStock and (function()
  local count = 0
  for i = 1, const.COLS do count = count + #stNoStock.tableau[i] end
  return count == 104
end)())

-- 收满 8 组、牌桌全空（真实里这种局会被清档，但格式本身不该拒收）
local gWon = newGame(1, SEED)
for i = 1, const.COLS do gWon.tableau[i] = {} end
gWon.stock = {}
gWon.foundations = { spades = 8, hearts = 0, diamonds = 0, clubs = 0 }
check("空牌桌 + 8 组收满也能编码", savegame.encode(gWon) ~= nil)
check("空牌桌能被读回", savegame.decode(savegame.encode(gWon)) ~= nil)

check("没有种子的牌局不编码（恢复不了 Restart）", (function()
  local g = newGame(4, SEED)
  g.seed = nil
  return savegame.encode(g) == nil
end)())
check("空表不编码", savegame.encode(nil) == nil and savegame.encode({}) == nil)

-- ===== 6. store：写 / 读 / 清 =====
section("6. 落盘接口：save / load / clear")

local store = fakeStore(nil)
check("空 store 读不到存档", savegame.load(store) == nil)
check("save 之后 store 里有内容", savegame.save(g4, store) == true and store.text ~= nil)
check("写一次就够（没有重复写）", store.writes == 1)

local back = savegame.load(store)
check("load 读回来的牌桌与原局一致", back and sameBoard(g4, back))

check("clear 之后读不到", savegame.clear(store) == true and savegame.load(store) == nil)
check("clear 走的是 remove", store.removes == 1)

-- store 缺失 / 抛错都不能让游戏崩
check("没有 store 时不崩、返回 false", savegame.save(g4, nil) == false)
check("没有 store 时 load 返回 nil", savegame.load(nil) == nil)
check("read 抛错时 load 返回 nil（坏盘不挡启动）", (function()
  local s = { read = function() error("disk on fire") end }
  return savegame.load(s) == nil
end)())
check("write 抛错时 save 返回 false（不挡这一局）", (function()
  local s = { write = function() error("full disk") end }
  return savegame.save(g4, s) == false
end)())
check("store 没有 remove 时 clear 退回写空", (function()
  local s = fakeStore(nil)
  s.remove = nil
  savegame.save(g4, s)
  savegame.clear(s)
  return s.text == "" and savegame.load(s) == nil
end)())

-- 文件大小：整个存档应该就是几百字节，别悄悄长成几十 KB
check("存档小于 1KB", #savegame.encode(g4) < 1024)

-- ===== 10. 棋谱（M23）：能量化落盘，坏了只丢棋谱不丢牌桌 =====
section("10. 棋谱：落盘 / 宽容 / 校验")

local gLog = newGame(4, SEED)
gLog.log = {
  { kind = "move", from = 1, index = 2, to = 3 },
  { kind = "deal" },
}
gLog.logCursor = 2
gLog.moves     = 2
local logText = savegame.encode(gLog)

check("有棋谱时写出 log 行", getLine(logText, "log") ~= nil)
check("log 行两条 = moves", getLine(logText, "log") == "m,1,2,3;d")

local stLog = savegame.decode(logText)
check("棋谱能读回", stLog ~= nil and stLog.log ~= nil and #stLog.log == 2)
check("第一条读回 move / from / index / to",
  stLog and stLog.log[1].kind == "move" and stLog.log[1].from == 1
  and stLog.log[1].index == 2 and stLog.log[1].to == 3)
check("第二条读回 deal", stLog and stLog.log[2].kind == "deal")

-- fromSave 把棋谱挂回牌局
local gRest = game.fromSave(stLog, makeRng(SEED))
check("恢复后 logCursor = moves", gRest ~= nil and gRest.logCursor == gRest.moves)
check("恢复后棋谱条数不变", gRest ~= nil and #gRest.log == 2)

-- 宽容：删掉 log 行 → 牌桌照收，只是没有复盘
local noLog = savegame.decode(dropLine(logText, "log"))
check("没有 log 行仍能读回牌桌", noLog ~= nil)
check("没有 log 行时 log 为 nil", noLog ~= nil and noLog.log == nil)

-- 宽容：log 行本身写坏 → 丢棋谱，牌桌保留
local badLog = savegame.decode(setLine(logText, "log", "m,99,1,2"))
check("列号越界的 log 被丢掉", badLog ~= nil and badLog.log == nil)

local junkLog = savegame.decode(setLine(logText, "log", "d;lol;d"))
check("认不出的动作整行丢弃", junkLog ~= nil and junkLog.log == nil)

-- 严格一点：条数必须等于 moves（每个动作恰好一步）
local shortLog = savegame.decode(setLine(logText, "log", "d"))
check("log 条数对不上 moves → 丢掉棋谱", shortLog ~= nil and shortLog.log == nil)

-- 真实牌局：从开局重放，终态必须与当前牌桌一致
local gReal = newGame(4, SEED)
game.dealFromStock(gReal)
game.dealFromStock(gReal)
local states, steps = game.replayStates(gReal)
check("真实棋谱能重放到当前步", steps == gReal.moves and steps == 2)
check("第 0 步与开局一致", steps >= 0 and sameBoard(states[0], gReal.initial))
check("重放终态与当前牌桌一致", sameBoard(states[steps], gReal))

-- ===== 汇总 =====
print("")
print(string.rep("=", 62))
print(string.format("RESULT: %d passed, %d failed", passed, failed))
print(string.rep("=", 62))

if failed > 0 then os.exit(1) end
