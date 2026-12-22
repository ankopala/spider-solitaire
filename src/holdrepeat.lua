-- src/holdrepeat.lua —— 按住按键的"越按越快"连发曲线（纯逻辑，不引用 love）
--
-- 【谁在用】M25 复盘屏的方向键翻页、M30 牌桌上的撤销/重做（Z / U / Y）。
--   两处共用同一套手感，不要各写一份间距常数。
--
-- 【为什么需要轮询】LÖVE 的 keypressed 默认只发一次（setKeyRepeat 没开），
--   所以"按住不放"以前等于"只走一格"。要看"现在还按着吗"只能在 update 里问。
--
-- 【速度形状】越按越快，但有个封顶：
--     t <= DELAY        第一次重复要等 DELAY（和常见键盘的 repeat delay 一个量级）
--     t >  DELAY        间隔 = FAST + (DELAY - FAST) * e^(-(t-DELAY)/TAU)
--   指数衰减看着比线性加速更像"按住就滑走了"，大约两秒到顶，封顶约 22 次/秒。
--
-- ⚠ 状态层不许碰 love：调用方从 ctx.keyDown 取"现在是否还按着"传进来；
--   没注入时 update 直接当"没按住" —— 终端测试不需要 mock 整个 love。
local M = {}

M.DELAY    = 0.30       -- 按住多久才开始连续触发
M.FAST     = 0.045      -- 最快间隔：再快就只是画面乱闪，读不出任何一步
M.TAU      = 0.85       -- 指数衰减的时间常数，越大加速越慢（0.60 时 1.7s 就到顶）
M.MAX_JUMP = 6          -- 一帧最多触发几步：卡了一帧也不会瞬移半局

-- 按住 t 秒之后，下次触发还要等多久。t <= DELAY 时取 DELAY，
-- 曲线在这里接上（连续，不会先慢后快跳一下）。
function M.interval(t)
  if t <= M.DELAY then return M.DELAY end
  local k = math.exp(-(t - M.DELAY) / M.TAU)
  return M.FAST + (M.DELAY - M.FAST) * k
end

-- 一次按住的计时状态。按下那一刻先手动执行一次动作（调用方负责），
-- 然后把这个表交给 advance 在 update 里推进。
function M.newHold()
  return { t = 0, acc = 0 }
end

-- 推进一帧：
--   h     M.newHold() 建的表（调用方可在上面挂 dir 之类的字段）
--   dt    本帧秒数
--   down  现在是否还按着（boolean）
--   fire  触发一次动作的函数；真的走了一步/翻了一页返回 true，
--         已到头/没得做返回 false
--
-- 返回更新后的 h；没按住（down 为假）返回 nil，调用方据此清掉 hold。
--
-- ⚠ 时序上刻意让 acc 从按下的那一刻就开始攒，而不是等满 DELAY 才开始：
--   否则第一次重复会拖到 0.6 秒，手感像"按了没反应，然后突然动一下"。
function M.advance(h, dt, down, fire)
  if not h or not down then return nil end

  h.t   = h.t + dt
  h.acc = h.acc + dt
  if h.t < M.DELAY then return h end

  local every = M.interval(h.t)
  local moved = 0

  while h.acc >= every and moved < M.MAX_JUMP do
    h.acc = h.acc - every
    local ok = fire()
    moved = moved + 1

    if not ok then
      h.acc = 0       -- 已经到头：别攒着，回头按另一边时要立刻响应
      break
    end
  end

  return h
end

return M
