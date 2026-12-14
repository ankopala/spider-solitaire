-- src/states/menu.lua —— 主菜单
--
-- 只做一件事：把玩家送到 settings（选难度）、seed（输入种子）、playing（接着上次那局）
-- 或者退出。键盘：↑↓ 移动焦点、Enter/空格 确认；鼠标：点谁算谁。

local const   = require("const")
local archive = require("src.archive")
local persist = require("src.persist")
local seed    = require("src.seed")
local text    = require("src.text")
local ui      = require("src.ui")

local M = {}

-- 按钮版式：整组以 ANCHOR_Y 为中心纵向排。
--
-- 【为什么按数量算，而不是写死四行坐标】
--   M21 之后按钮数会在 3（没有存档）和 4（有存档）之间变。写死两套坐标，
--   改一个数字就得记得改另一套；按数量算出来的两套版本高度都居中，改版式只改一处。
local BTN_W, BTN_H, BTN_GAP, ANCHOR_Y = 340, 60, 24, 446

function M.new(ctx)
  local s = { ctx = ctx, focus = 1, buttons = {}, entries = {} }

  -- Continue 的副标题：这一局是什么样。
  -- 只放"能认出来"的：难度 + 步数。种子已经在按钮下面这一行之外的地方出现过，
  -- 而且 340px 宽的按钮装不下三个字段（tiny 字号，这行最多约 220px）。
  local function saveSub(st)
    if not st then return nil end
    return string.format(text.menu_continue_sub,
      text.suitCount(st.difficulty or 4), st.moves or 0)
  end

  -- 按"有没有存档"重建按钮列表。
  -- ⚠ 不能把 Continue 做成一格永久空位：没有存档时那格什么都不画，
  --   菜单看上去像掉了一个按钮。
  function s:build()
    local cv   = self.ctx.pendingSave
    local defs = {}

    if cv then
      defs[#defs + 1] = {
        label   = text.menu_continue,
        sub     = saveSub(cv),
        primary = true,
        act     = function()
          -- 先把存档从 ctx 上摘下来再切状态：playing:enter 会立刻 autosave，
          -- 如果它同时又从 ctx 读一次，就会读到刚被覆盖的那份。
          local st = self.ctx.pendingSave
          self.ctx.pendingSave = nil
          self.ctx.sm:set("playing", { saved = st })
        end,
      }
    end

    defs[#defs + 1] = {
      label   = text.start_game,
      primary = not cv,           -- 没有存档时它才是主按钮
      act     = function() self.ctx.sm:set("settings") end,
    }
    defs[#defs + 1] = {
      label = text.menu_seed_btn,
      act   = function() self.ctx.sm:set("seed") end,
    }

    -- 归档（M24）：只在真的存过局时出现。没有就完全不占位置。
    local saved = self.entries or {}
    if #saved > 0 then
      defs[#defs + 1] = {
        label = text.menu_saved,
        sub   = string.format(text.menu_saved_sub, #saved,
          #saved == 1 and "" or "s"),
        act   = function() self.ctx.sm:set("saved") end,
      }
    end

    defs[#defs + 1] = {
      label = text.quit,
      act   = function() self.ctx.quit() end,
    }

    local n     = #defs

    -- M24：有了 Saved deals 之后最多会到 5 项（Continue / Start / seed / Saved / Quit）。
    -- 5 × 60 + 4 × 24 = 396，整组从 248 起 —— 会压到 246 那行统计文字。
    -- 所以只在 5 项时把按钮压到 52 高、间距 16：整组 324，从 284 起，仍居中于 446。
    local bh, gap = BTN_H, BTN_GAP
    if n >= 5 then
      bh, gap = 52, 16
    end

    local total = n * bh + (n - 1) * gap
    local y0    = math.floor(ANCHOR_Y - total / 2)

    -- 「last seed」那行在 y=274，而 4 项时按钮会从 290 起 —— 会压上两个像素。
    -- 有那行时把整组往下挪到 296 起（最后一项仍在 nav_hint 636 之上）。
    if self.ctx.lastSeed and not self.ctx.pendingSave and y0 < 296 then
      y0 = 296
    end

    local x     = (const.VW - BTN_W) / 2

    self.buttons = {}
    for i = 1, n do
      local d = defs[i]
      self.buttons[i] = ui.button{
        x     = x,
        y     = y0 + (i - 1) * (bh + gap),
        w     = BTN_W,
        h     = bh,
        label = d.label,
        sub   = d.sub,
        primary = d.primary,
        act   = d.act,
      }
    end

    -- 焦点夹住：4 项变 3 项（存档被清掉）时，别让 focus 指到不存在的按钮
    if self.focus > n then self.focus = n end
  end

  function s:enter()
    -- 存档可能在别处被改写（赢了清档、认输换了新局），进菜单时重读一次最省心。
    -- 读的是一个小文件，只在切进这一屏时发生一次，不是每帧。
    if self.ctx.reloadSave then self.ctx.reloadSave() end
    -- 归档同理：列表只在进菜单时读一次，决定要不要多一颗 Saved deals。
    self.entries = archive.load(self.ctx.archiveStore)
    self:build()
    self.focus = 1
    print("[state] menu")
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
    if n == 0 then return end
    if key == "up" or key == "w" then
      self.focus = (self.focus - 2) % n + 1        -- 循环上移
    elseif key == "down" or key == "s" then
      self.focus = (self.focus % n) + 1            -- 循环下移
    elseif key == "return" or key == "kpenter" or key == "space" then
      self:activate(self.focus)
    end
  end

  function s:draw(u)
    local mx, my = u and u.mouseX, u and u.mouseY

    ui.center(text.title,   "big",  124, const.COLOR_TEXT)
    ui.center(text.tagline, "tiny", 208, const.COLOR_TEXT_DIM)

    local st   = self.ctx.settings
    local diff = (st and st.difficulty) or 4

    -- 统计行：最高分 + 胜率合成一行（模板由 text.stats 挑，0 局不会出现 nan）
    local best, wins, games, pct = persist.statsFor(st, diff)
    local line = text.stats(best, wins, games, pct, false)
    if line then
      ui.center(line, "tiny", 246, const.COLOR_TEXT_DIM)
    end

    -- 上一局的种子：只在本次会话里有效（不落盘），冷启动不显示。
    -- 有存档时不画 —— Continue 那一项说的就是同一局，两行并排反而像两条信息。
    if ctx.lastSeed and not ctx.pendingSave then
      ui.center(string.format(text.menu_seed,
        seed.format(ctx.lastSeed), text.suitCount(ctx.lastSeedDiff or 4)),
        "tiny", 274, const.COLOR_TEXT_DIM)
    end

    for i, b in ipairs(self.buttons) do
      ui.drawButton(b, ui.hit(b, mx, my), i == self.focus)
    end

    ui.center(text.nav_hint, "tiny", 636, const.COLOR_TEXT_DIM)
  end

  return s
end

return M
