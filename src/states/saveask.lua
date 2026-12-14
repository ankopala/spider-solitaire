-- src/states/saveask.lua —— 一局结束后问"要不要留个复盘"（M24）
--
-- 只在【这局即将消失】时出现：
--   · 赢局离开结算屏（Play again / Main menu）
--   · Esc / 认输面板点 New deal（旧局会被新牌局覆盖）
-- 回主菜单不问 —— 自动存档还留着那一局，下次 Continue 能接着打。
-- 空局（一步没走）也不问：没有可复盘的内容。
--
-- 记账不在这里：New deal 的那一局败已经在 leave/resign 的按钮里记过了；
-- 赢了的那一局也在 playing 里记过。这里只负责"存档 + 继续"。

local const   = require("const")
local archive = require("src.archive")
local render  = require("src.render")
local seed    = require("src.seed")
local text    = require("src.text")
local ui      = require("src.ui")

local M = {}

function M.new(ctx)
  local s = {
    ctx     = ctx,
    g       = nil,
    result  = "lost",       -- "won" | "lost"
    next    = "playing",    -- 继续去哪："playing"（新局）| "menu"
    focus   = 1,
    buttons = {},
    t       = 0,
  }

  -- ===== 版式 =====
  s.pw, s.ph = 560, 300
  s.px = (const.VW - s.pw) / 2
  s.py = (const.VH - s.ph) / 2 - 6

  local bw, bh = 220, 56
  local gap    = 20
  local bx0    = s.px + (s.pw - (bw * 2 + gap)) / 2
  local by     = s.py + 200

  s.buttons[1] = ui.button{
    x = bx0, y = by, w = bw, h = bh,
    label   = text.saveask_save,
    primary = true,
    act     = function() s:save() end,
  }
  s.buttons[2] = ui.button{
    x = bx0 + bw + gap, y = by, w = bw, h = bh,
    label = text.saveask_skip,
    act   = function() s:proceed() end,
  }

  function s:enter(opts)
    opts = opts or {}
    self.g      = opts.game or nil
    self.result = opts.result or "lost"
    self.next   = opts.next or "playing"
    self.focus  = 1                 -- 默认落在 Save：这是玩家叫出来的对话框
    self.t      = 0
    print(string.format("[state] saveask (%s -> %s)", self.result, self.next))
  end

  function s:update(dt)
    self.t = self.t + dt
  end

  function s:leave()
    self.g = nil
  end

  -- 存档失败（没有 store / 条目非法）也照样继续 —— 不能因为归档失败把玩家卡住。
  function s:save()
    local e = self.g and archive.entryFromGame(
      self.g, self.result, self.ctx.now and self.ctx.now() or 0)

    if e then
      local list = archive.load(self.ctx.archiveStore)
      if archive.add(list, e) then
        archive.save(list, self.ctx.archiveStore)
      end
    end

    self:proceed()
  end

  -- ⚠ sm:set 同步：调用之后不许再碰 self / self.g。
  function s:proceed()
    self.ctx.sm:set(self.next)
  end

  function s:activate(i)
    self.focus = i
    self.buttons[i].act()
  end

  function s:mousepressed(mx, my, button)
    if button ~= 1 then return end
    for i, b in ipairs(self.buttons) do
      if ui.hit(b, mx, my) then
        self:activate(i)
        return
      end
    end
  end

  function s:keypressed(key)
    local n = #self.buttons
    -- 刻意不绑 W/S：这里 S 很容易被读成 Save，而它实际是"下移焦点"。
    if key == "left" or key == "a" or key == "up" then
      self.focus = (self.focus - 2) % n + 1
    elseif key == "right" or key == "d" or key == "down" then
      self.focus = (self.focus % n) + 1
    elseif key == "return" or key == "kpenter" or key == "space" then
      self:activate(self.focus)
    elseif key == "escape" then
      -- Esc = 不存，继续。破坏性动作已经发生（这局已经算结束），
      -- 这里只是放弃归档，不是"回到牌桌"。
      self:proceed()
    end
  end

  function s:draw(u)
    local mx, my = u and u.mouseX, u and u.mouseY
    local k = math.min(1, (self.t or 0) / 0.18)

    if self.g then
      render.draw(self.g, { mouseX = mx, mouseY = my, hideActions = true })
    end

    ui.dim(const.HUD_H, 0.82 * k)
    ui.panel(self.px, self.py, self.pw, self.ph, k)

    ui.center(text.saveask_title, "big", self.py + 22, const.COLOR_TEXT, k)
    ui.center(text.saveask_lede, "tiny", self.py + 92, const.COLOR_TEXT_DIM, k)

    if self.g then
      local resultText = (self.result == "won") and text.saveask_won or text.saveask_lost
      ui.center(string.format("%s   %s   score %d   %d moves",
        text.suitCount(self.g.difficulty), resultText,
        self.g.score or 0, self.g.moves or 0),
        "small", self.py + 126, const.COLOR_TEXT, k)

      if self.g.seed then
        ui.center(string.format(text.seed_chip, seed.format(self.g.seed)),
          "tiny", self.py + 160, const.COLOR_TEXT_DIM, k)
      end
    end

    for i, b in ipairs(self.buttons) do
      ui.drawButton(b, ui.hit(b, mx, my), i == self.focus, k, false)
    end

    ui.center(text.nav_hint, "tiny", self.py + self.ph - 24, const.COLOR_TEXT_DIM, k)
  end

  return s
end

return M
