-- src/states/review.lua —— 复盘屏（M23）
--
-- 【它是什么】把这一局的棋谱（game.log）从开局重放一遍，← / → 逐步查看。
--   · 只读：不改真实牌局，退出后原样回到 playing / won；
--   · 不存"每一步的快照"：replayStates 用开局 + 动作序列重放，几百步也就几百次规则调用；
--   · 除了 draw 不碰 love —— 所以"进 / 退 / 跳 / 返回"能在终端里测（states_smoke）。
--
-- 【不做什么】不评分、不给建议。它只是把"我到底怎么打的"摆出来；
--   走法优劣要等以后把 hint 升级成带 lookahead 的估值才有意义。

local const  = require("const")
local game   = require("src.game")
local holdrepeat = require("src.holdrepeat")   -- M25：按住连发曲线（和 M30 撤销/重做共用）
local render = require("src.render")
local text   = require("src.text")
local ui     = require("src.ui")

local M = {}

-- 底部控制条几何。放在这里而不是 const，是因为只有这一屏用得到，
-- 不像 Undo/Redo 那样还要参与牌桌的命中检测。
local BTN_W, BTN_H = 110, 40
local BTN_Y        = 668        -- 底部留 12px；再往下会贴到窗口边
local GAP          = 180        -- 两颗按钮之间的空档（中间放 "step k / n"）
local DESC_Y       = 644        -- 动作描述（foundation 下沿 642 之后）
local STEP_Y       = 676

-- ===== 按住方向键连续翻页（M25）=====
--
-- 曲线、延迟、封顶都收在 src/holdrepeat.lua（M30 起撤销/重做也共用同一套）。
-- 这一屏只负责：方向键按下时记一个 hold，每帧问 ctx.keyDown 是否还按着，
-- 到了就调用 self:step(dir)。
-- ⚠ 状态层不许碰 love：没注入 ctx.keyDown 时 update 什么都不做。
function M.repeatInterval(t)
  return holdrepeat.interval(t)
end

function M.new(ctx)
  local s = {
    ctx      = ctx,
    live     = nil,        -- 真实牌局：退出后原样回去
    meta     = nil,        -- 显示用的 (difficulty, seed, log)；归档时没有 live
    returnTo = "playing",  -- "playing" | "won" | "saved"
    summary  = nil,        -- 从结算屏进来时带着，退出要还原
    states   = {},         -- [0..n]，下标 0 = 开局
    n        = 0,
    idx      = 0,
    hold     = nil,         -- 按住方向键的状态：{ dir = ±1, t, acc }
  }

  local cx = const.VW / 2
  s.prevBtn = ui.button{
    x = cx - GAP / 2 - BTN_W, y = BTN_Y, w = BTN_W, h = BTN_H,
    label = text.review_prev,
  }
  s.nextBtn = ui.button{
    x = cx + GAP / 2,         y = BTN_Y, w = BTN_W, h = BTN_H,
    label = text.review_next,
  }

  function s:enter(opts)
    opts = opts or {}
    self.live     = opts.game or nil
    self.returnTo = opts.returnTo or "playing"
    self.summary  = opts.summary or nil
    self.unavailable = false

    if opts.states then
      -- 归档条目（M24）：states 已经在 Saved deals 列表里建好，这里只负责显示。
      self.states      = opts.states
      self.n           = opts.n or 0
      self.meta        = opts.meta or {}
      self.unavailable = opts.unavailable or false
    else
      self.meta = self.live
      self.states, self.n = game.replayStates(self.live)

      -- 旧存档（没有棋谱）/ 手改过的存档：重放对不上真实牌桌。
      -- 这时只画当前牌桌、明确说"没有复盘"，而不是拿开局冒充这一局。
      self.unavailable = (self.n == 0 and self.live and (self.live.moves or 0) > 0)
      if self.n == 0 and self.states[0] == nil then
        self.states = { [0] = game.snapshot(self.live) }
      end
    end

    self.idx = self.n              -- 进来先停在最新一步
    self.hold = nil                -- 上一屏可能留着"按住"状态，别带进来

    print(string.format("[state] review (%d step(s), back to %s%s)",
      self.n, self.returnTo, self.unavailable and ", no replay" or ""))
  end

  function s:leave()
    -- 复盘的数据块可能不小（几百份快照），离开时松掉，别跟着状态对象一直占着
    self.live, self.summary, self.states, self.meta = nil, nil, {}, nil
    self.n, self.idx, self.hold = 0, 0, nil
  end

  -- 把某一步的快照包成 render 认得的牌桌。
  -- 复盘不提供选中 / 落点 / 动画，所以这几项一律清空。
  function s:view()
    local snap = self.states[self.idx]
    if not snap then return nil end
    return {
      tableau     = snap.tableau,
      stock       = snap.stock,
      foundations = snap.foundations,
      score       = snap.score,
      moves       = snap.moves,
      difficulty  = self.meta and self.meta.difficulty,
      seed        = self.meta and self.meta.seed,
      selected    = nil,
      rejectCol   = nil,
      message     = "",
      events      = {},
      history     = {},
      redo        = {},
    }
  end

  function s:step(d)
    local i = self.idx + d
    if i < 0 then i = 0 end
    if i > self.n then i = self.n end
    self.idx = i
  end

  -- 按住方向键：每过一小段时间自动翻一页，间隔随按住时长指数变短（见 M25 的常量）。
  --
  -- 时序上刻意让 acc 从按下的那一刻就开始攒，而不是等满 HOLD_DELAY 才开始：
  -- 否则第一次重复会拖到 0.6 秒，手感像"按了没反应，然后突然动一下"。
  function s:update(dt)
    local h = self.hold
    if not h then return end

    local kd = self.ctx and self.ctx.keyDown
    if not kd then return end           -- 没注入（终端测试）：不装作按住了

    -- 同时认别名键（a / d），否则用 a 进入、按 left 继续时会立刻被判成松手
    local key = (h.dir < 0) and "left" or "right"
    local alt = (h.dir < 0) and "a"    or "d"
    local down = kd(key) or kd(alt)

    self.hold = holdrepeat.advance(h, dt, down, function()
      local before = self.idx
      self:step(h.dir)
      return self.idx ~= before
    end)
  end

  -- 当前这一步发生了什么（"从哪搬到哪" / "补了一轮" / "开局"）
  function s:moveText()
    if self.unavailable then return text.review_unavailable end
    if self.idx == 0 then return text.review_start end

    local a = self.meta and self.meta.log and self.meta.log[self.idx]
    if not a then return text.review_none end

    if a.kind == "deal" then
      return string.format(text.review_deal, self.idx, self.n)
    end
    return string.format(text.review_move, self.idx, self.n, a.from, a.index, a.to)
  end

  -- 退出：从哪来、回哪去。
  -- ⚠ 从结算屏进来时 won:leave 已经把它的 summary / g 清空了，
  --   但 opts 里那份表还握着引用 —— 原样传回去，结算屏就还是那一屏。
  function s:back()
    if self.returnTo == "won" and self.summary then
      self.ctx.sm:set("won", self.summary)
    elseif self.returnTo == "saved" then
      self.ctx.sm:set("saved")
    else
      self.ctx.sm:set("playing", { resume = true })
    end
  end

  local function inside(b, mx, my)
    return mx >= b.x and mx <= b.x + b.w and my >= b.y and my <= b.y + b.h
  end

  function s:mousepressed(mx, my, button)
    if button ~= 1 then return end
    if self.idx > 0 and inside(self.prevBtn, mx, my) then
      self:step(-1)
      return
    end
    if self.idx < self.n and inside(self.nextBtn, mx, my) then
      self:step(1)
      return
    end
  end

  function s:keypressed(key)
    if key == "left" or key == "a" then
      self:step(-1)
      self.hold = { dir = -1, t = 0, acc = 0 }      -- 按住不放 → update 里继续翻
    elseif key == "right" or key == "d" then
      self:step(1)
      self.hold = { dir = 1, t = 0, acc = 0 }
    elseif key == "home" then
      self.hold = nil                               -- 跳转后别再自动翻
      self.idx = 0
    elseif key == "end" then
      self.hold = nil
      self.idx = self.n
    elseif key == "escape" or key == "v" or key == "backspace" then
      self:back()
      return                     -- sm:set 同步，之后不许再碰 self
    end
  end

  function s:draw(u)
    local mx, my = u and u.mouseX, u and u.mouseY

    local g = self:view()
    if g then
      render.draw(g, {
        mouseX      = mx,
        mouseY      = my,
        hideActions = true,              -- 历史牌桌上没有"撤销/重做"可点
        hudHint     = text.review_hud,   -- 顶栏右侧换成 "review v / esc: back"
      })
    end

    -- 动作描述：这一步到底走了什么
    ui.center(self:moveText(), "tiny", DESC_Y, const.COLOR_TEXT_DIM)

    -- 步数：夹在 Prev / Next 中间
    ui.center(string.format("%d / %d", self.idx, self.n), "small", STEP_Y,
      self.n > 0 and const.COLOR_TEXT or const.COLOR_TEXT_DIM)

    -- 两颗翻页按钮：到头的那一侧压暗（按钮本身还在，位置不跳）
    local canPrev = self.idx > 0
    local canNext = self.idx < self.n
    ui.drawButton(self.prevBtn, canPrev and inside(self.prevBtn, mx, my), false,
      canPrev and 1 or 0.35)
    ui.drawButton(self.nextBtn, canNext and inside(self.nextBtn, mx, my), false,
      canNext and 1 or 0.35)

    -- 右下角的退出提示
    local ft = render.font("tiny")
    ui.left(text.review_back, "tiny",
      const.VW - 24 - ft:getWidth(text.review_back), STEP_Y,
      const.COLOR_TEXT_DIM)
  end

  return s
end

return M
