-- src/states/saved.lua —— 归档列表：Saved deals（M24）
--
-- 只做两件事：把 archive.txt 里的条目列出来，选中一条交给 review 屏。
-- 归档最多 20 条，一屏放得下，不做分页 / 滚动。
--
-- 除了 draw 不碰 love —— os.date 是标准 Lua，不依赖 LÖVE。

local const   = require("const")
local archive = require("src.archive")
local game    = require("src.game")
local render  = require("src.render")
local text    = require("src.text")
local ui      = require("src.ui")

local M = {}

local ROW_H  = 23
local ROW_PAD = 28          -- 列表左右各缩进

function M.new(ctx)
  local s = {
    ctx     = ctx,
    entries = {},
    focus   = 1,
    t       = 0,
  }

  s.pw, s.ph = 920, 600
  s.px = (const.VW - s.pw) / 2       -- 180
  s.py = (const.VH - s.ph) / 2 - 0   -- 60

  s.listY = s.py + 92
  s.rowX  = s.px + ROW_PAD
  s.rowW  = s.pw - ROW_PAD * 2

  function s:enter()
    self.entries = archive.load(self.ctx.archiveStore)
    -- 从复盘回来时停在刚才那一条，而不是跳回第 1 条
    local want = self.ctx.savedFocus or 1
    self.focus = math.min(want, math.max(1, #self.entries))
    self.t     = 0
    print(string.format("[state] saved deals (%d)", #self.entries))
  end

  function s:leave()
    self.entries = {}
  end

  function s:update(dt)
    self.t = self.t + dt
  end

  function s:rowY(i)
    return self.listY + (i - 1) * ROW_H
  end

  function s:step(d)
    local n = #self.entries
    if n == 0 then return end
    self.focus = (self.focus - 1 + d) % n + 1
  end

  -- 一行的文字。抽成方法而不是写在 draw 里，是为了能在终端断言内容
  -- （draw 里的字符串没人测得到，而这一行现在有 8 个字段，挤一挤就会串位）。
  -- os.date 是标准 Lua，不碰 love，所以这里可以放心用。
  function s:rowText(i)
    local e = self.entries[i]
    if not e then return "" end

    local date = os.date("%Y-%m-%d %H:%M", e.t or 0)
    local res  = (e.result == "won") and text.saved_won or text.saved_lost

    -- seed 放最右：它是这一局唯一的身份，配合菜单的 *Play a seed* 能原样重玩。
    -- 归档一直存着它（archive.txt 的 seed= 行），以前只是没显示出来。
    --
    -- score / moves / seed 都用定宽右对齐：位数的差别（1204 与 497、5 位与 10 位）
    -- 会让后面几列整体左右跳，十几行列在一起就看出参差了。
    -- 用 tostring 而不是 %d：10 位种子在 32 位 long 的平台上 %d 会截断。
    return string.format("%2d   %s   %-7s   %-4s   score %4d   %3d moves   seed %10s",
      i, date, text.suitCount(e.difficulty), res, e.score or 0, e.moves or 0,
      tostring(e.seed))
  end

  -- 打开选中条目：先把 states 建好再切屏 —— review 只负责显示。
  function s:open(i)
    local e = self.entries[i]
    if not e then return end
    self.ctx.savedFocus = i          -- 回来时停在这一条

    local states, n = archive.states(e, self.ctx)
    local unavailable = (n == 0 and #e.log > 0)

    -- 连开局都建不出来（没有 newRng / 条目太旧）：用一张初始牌桌兜底，
    -- 并明确标成"没有复盘"，不留在空白屏上。
    if not states[0] then
      if not self.ctx.newRng then return end
      local g = game.new(e.difficulty, self.ctx.newRng(e.seed), e.seed)
      states = { [0] = game.snapshot(g) }
      n = 0
      unavailable = true
    end

    self.ctx.sm:set("review", {
      states      = states,
      n           = n,
      returnTo    = "saved",
      meta        = { difficulty = e.difficulty, seed = e.seed, log = e.log },
      unavailable = unavailable,
    })
  end

  local function insideRow(self, mx, my)
    if not mx or not my then return nil end
    if mx < self.rowX or mx > self.rowX + self.rowW then return nil end
    local rel = my - self.listY
    if rel < 0 then return nil end
    local i = math.floor(rel / ROW_H) + 1
    if i > #self.entries then return nil end
    return i
  end

  function s:mousepressed(mx, my, button)
    if button ~= 1 then return end
    local i = insideRow(self, mx, my)
    if i then
      self.focus = i
      self:open(i)
    end
  end

  function s:keypressed(key)
    if key == "up" or key == "w" then
      self:step(-1)
    elseif key == "down" or key == "s" then
      self:step(1)
    elseif key == "home" then
      if #self.entries > 0 then self.focus = 1 end
    elseif key == "end" then
      if #self.entries > 0 then self.focus = #self.entries end
    elseif key == "return" or key == "kpenter" or key == "space" then
      self:open(self.focus)
    elseif key == "escape" then
      self.ctx.sm:set("menu")
    end
  end

  function s:draw(u)
    local mx, my = u and u.mouseX, u and u.mouseY
    local ft = render.font("tiny")

    ui.dim(0, 0.86)                    -- 整屏压暗：这是菜单下面的独立一屏
    ui.panel(self.px, self.py, self.pw, self.ph, 1)

    ui.center(text.saved_title, "big", self.py + 18, const.COLOR_TEXT)

    if #self.entries == 0 then
      ui.center(text.saved_empty, "small", self.py + 240, const.COLOR_TEXT_DIM)
    else
      local hotRow = insideRow(self, mx, my)

      for i = 1, #self.entries do
        local y = self:rowY(i)

        if i == self.focus or i == hotRow then
          love.graphics.setColor(
            i == hotRow and const.COLOR_BTN_FILL_HOT or const.COLOR_BTN_FILL_ACTIVE)
          love.graphics.rectangle("fill", self.rowX, y - 1, self.rowW, ROW_H - 2, 6, 6)

          -- 描一道边，否则整行只是一条横杠，读不出"这是一行可点的记录"
          love.graphics.setColor(const.COLOR_BTN_LINE)
          love.graphics.rectangle("line", self.rowX, y - 1, self.rowW, ROW_H - 2, 6, 6)
        end

        local line = self:rowText(i)

        local ink = (i == hotRow) and const.COLOR_TEXT_HOT or const.COLOR_TEXT
        love.graphics.setColor(ink)
        love.graphics.setFont(ft)
        love.graphics.print(line, self.rowX + 14,
          y + (ROW_H - ft:getHeight()) / 2)
      end
    end

    love.graphics.setColor(const.COLOR_TEXT)
    ui.center(text.saved_hint, "tiny", self.py + self.ph - 26, const.COLOR_TEXT_DIM)
  end

  return s
end

return M
