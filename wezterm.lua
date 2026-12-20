------------------------------------------------------------
-- WezTerm 配置 · Tabby 风格增强版
-- -----------------------------------------------------------
-- 1) 窗口内 SSH 主机管理：GUI 新增 / 编辑 / 删除 / 连接（不用改配置文件）
-- 2) 快捷键分屏 + 鼠标点击分屏菜单
-- 3) 窗格位置交换（可视化选择）与整体轮换
-- 4) 窗口内点击（Ctrl+Shift+单击 / Ctrl+,）打开「设置中心」，全部用 UI 配置
-- 5) 标签页重命名（F2，或设置中心第一层 r）
--
-- 运行时数据（不放进本文件，避免污染配置）：
--   ~/.config/wezterm/settings.lua    由 UI 写入的外观 / 行为设置
--   ~/.config/wezterm/ssh_hosts.lua   由 UI 写入的 SSH 主机列表
------------------------------------------------------------
local wezterm = require 'wezterm'
local act = wezterm.action
local act_cb = wezterm.action_callback
local config = wezterm.config_builder()

------------------------------------------------------------
-- 0. 路径与文件工具
------------------------------------------------------------
local CONFIG_DIR = wezterm.config_dir or (wezterm.home_dir .. '/.config/wezterm')
local SETTINGS_FILE = CONFIG_DIR .. '/settings.lua'
local HOSTS_FILE = CONFIG_DIR .. '/ssh_hosts.lua'

local function read_file(path)
  local f = io.open(path, 'r')
  if not f then return nil end
  local data = f:read('*a')
  f:close()
  return data
end

local function write_file(path, data)
  local f = io.open(path, 'w')
  if not f then return false end
  f:write(data)
  f:close()
  return true
end

local function file_exists(path)
  local f = io.open(path, 'rb')
  if f then
    f:close()
    return true
  end
  return false
end

-- 读取一个 "return {...}" 形式的 lua 数据文件
local function load_table_file(path)
  local chunk = loadfile(path)
  if not chunk then return nil end
  local ok, res = pcall(chunk)
  if ok and type(res) == 'table' then return res end
  return nil
end

local function lua_quote(str)
  str = tostring(str)
  str = str:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n'):gsub('\r', '\\r'):gsub('\t', '\\t')
  return '"' .. str .. '"'
end

local function is_array(tbl)
  local count = 0
  for _ in pairs(tbl) do count = count + 1 end
  if count == 0 then return true end
  return count == #tbl
end

local function serialize(value, indent)
  indent = indent or ''
  local kind = type(value)
  if kind == 'string' then return lua_quote(value) end
  if kind == 'number' or kind == 'boolean' then return tostring(value) end
  if kind ~= 'table' then return 'nil' end

  local parts = {}
  local child = indent .. '  '
  if is_array(value) then
    for _, item in ipairs(value) do
      parts[#parts + 1] = child .. serialize(item, child)
    end
  else
    local keys = {}
    for k in pairs(value) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(keys) do
      local key = k
      if type(k) ~= 'string' or not k:match('^[%a_][%w_]*$') then
        key = '[' .. (type(k) == 'string' and lua_quote(k) or tostring(k)) .. ']'
      end
      parts[#parts + 1] = child .. key .. ' = ' .. serialize(value[k], child)
    end
  end
  if #parts == 0 then return '{}' end
  return '{\n' .. table.concat(parts, ',\n') .. ',\n' .. indent .. '}'
end

------------------------------------------------------------
-- 1. 设置项（UI 可改，落盘到 settings.lua）
------------------------------------------------------------
local DEFAULT_SETTINGS = {
  font_size = 12,
  color_scheme = 'Everforest Dark (Gogh)',
  window_background_opacity = 0.93,
  text_background_opacity = 1.0,
  background_image = '',
  -- 新开窗口的默认大小（列 × 行）；WezTerm 改不了当前窗口尺寸，只对之后新开的窗口生效
  initial_cols = 140,
  initial_rows = 30,
  -- 标签最小宽度（格）。0 = 不设置，完全用 WezTerm 自带规则（标题多宽 tab 就多宽，上限 tab_max_width）
  -- WezTerm 没有 tab_min_width 这个选项，只能靠把标题补空格撑宽，见文件后部 format-tab-title
  tab_min_width = 0,
  hide_tab_bar_if_only_one_tab = false,
  window_close_confirmation = 'AlwaysPrompt',
  default_shell = 'C:/Applications/Git/bin/bash.exe',
  ssh_default_user = 'root',
  binds = {},
  vim_menu = false,
}

local settings = {}
for k, v in pairs(DEFAULT_SETTINGS) do settings[k] = v end
do
  local saved = load_table_file(SETTINGS_FILE)
  if saved then
    for k, v in pairs(saved) do
      if DEFAULT_SETTINGS[k] ~= nil and type(v) == type(DEFAULT_SETTINGS[k]) then
        settings[k] = v
      end
    end
  end
end

local notify -- 前置声明，后面实现

------------------------------------------------------------
-- 1.5 可自定义的全局快捷键（设置中心 → 快捷键配置 里改）
------------------------------------------------------------
-- 值形如 "CTRL|SHIFT|d"：最后一段是按键，前面的都是修饰键
local BIND_SPECS = {
  { id = 'settings',    label = '设置中心',   mods = 'CTRL',           key = ',' },
  { id = 'split_right', label = '左右分屏',   mods = 'CTRL|SHIFT',     key = 'd' },
  { id = 'split_down',  label = '上下分屏',   mods = 'CTRL|SHIFT',     key = 'Enter' },
  { id = 'pane_menu',   label = '窗格菜单',   mods = 'CTRL|SHIFT',     key = ' ' },
  { id = 'swap_pane',   label = '窗格换位',   mods = 'CTRL|SHIFT',     key = 'o' },
  { id = 'ssh',         label = 'SSH 管理',   mods = 'CTRL|SHIFT',     key = 's' },
  { id = 'rename_tab',  label = '重命名标签', mods = 'NONE',           key = 'F2' },
  { id = 'reload',      label = '重载配置',   mods = 'CTRL|SHIFT|ALT', key = 'l' },
}

local KEY_ALIASES = {
  SPACE = ' ', ENTER = 'Enter', ESC = 'Escape', TAB = 'Tab',
  BACKSLASH = 'phys:Backslash', COMMA = 'phys:Comma',
}

-- "CTRL+SHIFT+D" / "ctrl|shift|d" / "F2" / "CTRL+SHIFT+SPACE" → { mods = 'CTRL|SHIFT', key = 'd' }
local function parse_bind(text)
  local parts = {}
  -- 末尾补一个分隔符，配合非贪婪匹配能保留“空格键”这种空白的 token
  for raw in (tostring(text or '') .. '|'):gmatch('(.-)[|+]') do
    local p = raw:gsub('^%s+', ''):gsub('%s+$', '')
    if p == '' then
      if raw ~= '' then parts[#parts + 1] = ' ' end -- 就是一个空格键
    else
      parts[#parts + 1] = p
    end
  end
  if #parts == 0 then return nil, '没有识别到按键' end
  local key = parts[#parts]
  table.remove(parts)
  local mods = {}
  for _, m in ipairs(parts) do
    local up = m:upper()
    if up == 'CTRL' or up == 'CONTROL' then
      mods[#mods + 1] = 'CTRL'
    elseif up == 'SHIFT' then
      mods[#mods + 1] = 'SHIFT'
    elseif up == 'ALT' or up == 'OPTION' then
      mods[#mods + 1] = 'ALT'
    elseif up == 'SUPER' or up == 'WIN' or up == 'CMD' or up == 'META' then
      mods[#mods + 1] = 'SUPER'
    elseif up == 'NONE' then
      -- 显式写 NONE 表示“不要修饰键”，忽略即可
    else
      return nil, '认不出的修饰键：' .. m
    end
  end
  if key:upper() ~= ' ' and KEY_ALIASES[key:upper()] then key = KEY_ALIASES[key:upper()] end
  key = key:gsub('^([fF])(%d+)$', function(_, n) return 'F' .. n end) -- f2 → F2
  return { mods = (#mods > 0 and table.concat(mods, '|') or 'NONE'), key = key }
end

-- 显示宽度（中文占两格）；拿不到 column_width 就退回字符数
local function dw(s)
  local ok, n = pcall(function() return wezterm.column_width(s) end)
  if ok and type(n) == 'number' then return n end
  return #tostring(s or '')
end

-- 按显示宽度右边补空格（用来把菜单排成表格的样子）
local function pad_dw(s, width)
  s = tostring(s or '')
  return s .. string.rep(' ', math.max(0, width - dw(s)))
end

local function bind_string(id)
  local usr = type(settings.binds) == 'table' and settings.binds[id] or nil
  if type(usr) == 'string' and usr ~= '' then return usr end
  for _, s in ipairs(BIND_SPECS) do
    if s.id == id then return s.mods .. '|' .. s.key end
  end
end

-- 显示用：CTRL+SHIFT+D / F2 / CTRL+SHIFT+Space
local function bind_display(id)
  local raw = bind_string(id)
  local b = parse_bind(raw)
  if not b then return tostring(raw or '') end
  local key = b.key
  if key == ' ' then key = 'Space' elseif #key == 1 then key = key:upper() end
  if b.mods == 'NONE' then return key end
  return b.mods:gsub('|', '+') .. '+' .. key
end

local all_keys -- 前置声明：真正拼装键位表的地方在文件末尾

if type(settings.binds) ~= 'table' then settings.binds = {} end

-- binds 用“写时复制”：换掉整张表而不是原地改，这样 dirty 判断和“放弃修改”都能生效
local function set_bind(id, value)
  local copy = {}
  for k, v in pairs(settings.binds or {}) do copy[k] = v end
  copy[id] = value
  settings.binds = copy
end

local function clear_binds()
  settings.binds = {}
end

-- 磁盘上的基线值：用于「即时预览 + 退出时确认保存」
-- settings 是当前正在预览的值，saved_settings 是上次写入磁盘的值。
local saved_settings = {}
local function snapshot_settings()
  local copy = {}
  for k, v in pairs(settings) do copy[k] = v end
  return copy
end
saved_settings = snapshot_settings()

-- 有没有被改过（只比较 DEFAULT_SETTINGS 里的键）
local function settings_dirty()
  for k, v in pairs(DEFAULT_SETTINGS) do
    if settings[k] ~= saved_settings[k] then return true end
  end
  return false
end

-- 放弃预览：回到磁盘上的值
local function revert_settings()
  for k, v in pairs(DEFAULT_SETTINGS) do
    settings[k] = saved_settings[k]
  end
end

local function save_settings(window)
  local ok = write_file(
    SETTINGS_FILE,
    '-- 由「WezTerm 设置中心」自动生成，可手动修改\nreturn ' .. serialize(settings) .. '\n'
  )
  if ok then
    saved_settings = snapshot_settings()
  elseif window then
    notify(window, '设置写入失败：' .. SETTINGS_FILE)
  end
  return ok
end

------------------------------------------------------------
-- 2. SSH 主机列表（UI 可改，落盘到 ssh_hosts.lua）
------------------------------------------------------------
local function load_hosts()
  local raw = load_table_file(HOSTS_FILE)
  if type(raw) ~= 'table' then return {} end
  local list = {}
  for _, h in ipairs(raw) do
    if type(h) == 'table' and h.host and tostring(h.host) ~= '' then
      list[#list + 1] = {
        name = tostring(h.name or ''),
        user = tostring(h.user or settings.ssh_default_user),
        host = tostring(h.host),
        port = tonumber(h.port) or 22,
        identity = tostring(h.identity or ''),
      }
    end
  end
  return list
end

local function save_hosts(hosts)
  return write_file(
    HOSTS_FILE,
    '-- SSH 主机列表（由「WezTerm 设置中心」维护）\nreturn ' .. serialize(hosts) .. '\n'
  )
end

-- 找一个可用的 ssh 客户端
local SSH_BIN
for _, p in ipairs {
  'C:/Windows/System32/OpenSSH/ssh.exe',
  'C:/Program Files/OpenSSH/ssh.exe',
  'C:/Program Files/Git/usr/bin/ssh.exe',
  'C:/Applications/Git/usr/bin/ssh.exe',
} do
  if file_exists(p) then
    SSH_BIN = p
    break
  end
end

local function host_label(h)
  local name = (h.name ~= '' and h.name) or h.host
  return string.format('%s  ·  %s@%s:%d', name, h.user, h.host, h.port)
end

local function ssh_argv(h)
  local args = { SSH_BIN or 'ssh' }
  args[#args + 1] = '-p'
  args[#args + 1] = tostring(h.port or 22)
  if h.identity and h.identity ~= '' then
    args[#args + 1] = '-i'
    args[#args + 1] = h.identity
  end
  local user = (h.user ~= '' and h.user) or settings.ssh_default_user
  args[#args + 1] = user .. '@' .. h.host
  return args
end

------------------------------------------------------------
-- 3. UI 基础件（都是窗口内原生浮层，支持鼠标点击）
------------------------------------------------------------
function notify(window, message)
  pcall(function()
    window:toast_notification('WezTerm', message, nil, 2500)
  end)
end

-- 配置项“序号”快捷键（WezTerm 的 alphabet 机制）：数字优先，字母里跳过 h / l / g
-- ——h 留给“上一级”，l / g / G 留给 vim 风格的按键，避免序号和它们撞车。
-- 菜单项可以带 key = 'x' 指定固定字母（如 n 新建 / r 重命名 / x 关闭 / d 导航 / i 关于），
-- 指定了的优先占位，后面的自动序号跳过这些字母（按用户的规矩：快捷键优先于序号）。
-- key = false 表示「这一项不安排快捷键」（如首页最下方的“退出设置中心”）。
-- WezTerm 的 alphabet 允许比 choices 短：字母表是按下标一一对应的前缀，
-- 所以只要把不要快捷键的项放在最后，砍掉尾部就是天然“没有序号”。
local QUICK_POOL = '123456789abcdefijkmnopqrstuvwxyz'

local function quick_alphabet(choices)
  if #choices == 0 or #choices > #QUICK_POOL + 1 then return nil end
  local used = { h = true } -- h 固定留给「返回上一层」
  local out, n = {}, 0
  for _, c in ipairs(choices) do
    if c.key == false then break end
    if c.id == 'back' then
      out[#out + 1] = 'h'
    elseif type(c.key) == 'string' and #c.key == 1 and not used[c.key] then
      used[c.key] = true
      out[#out + 1] = c.key
    else
      local picked
      while n <= #QUICK_POOL do
        n = n + 1
        local cand = QUICK_POOL:sub(n, n)
        if cand ~= '' and not used[cand] then
          used[cand] = true
          picked = cand
          break
        end
      end
      if not picked then break end
      out[#out + 1] = picked
    end
  end
  return table.concat(out)
end

-- on_cancel：Esc / 点浮层外面关闭时的回调（设置中心用它来做“退出前确认保存”）
local vim_open -- 前置声明：vim 键菜单（实现在文件末尾，因为要用到状态栏那套配色函数）

local function open_menu(window, pane, title, choices, on_select, description, on_cancel)
  -- vim 键菜单模式：不用内置浮层，改由 key table 接管按键，这样 l / gg / G 才有着落
  if settings.vim_menu and vim_open then
    if vim_open(window, pane, title, choices, on_select, description, on_cancel) then return end
  end
  local alpha = quick_alphabet(choices)
  -- 短列表走“序号模式”（打数字/字母直接选中，其他键不误伤）；
  -- 长列表（主题配色等）才开模糊过滤，方便输入关键词找。
  local fuzzy = (#choices > 12)
  window:perform_action(act.InputSelector {
    title = title,
    choices = choices,
    fuzzy = fuzzy,
    alphabet = alpha,
    description = description
      or (fuzzy
        and '↑↓ 移动 · 输入关键词过滤 · Enter 确认 · Esc 取消'
        or '↑↓ 移动 · 数字/字母直选 · Enter 确认 · h 返回 · Esc 取消'),
    action = act_cb(function(w, p, id, label)
      if id == nil and label == nil then
        if on_cancel then on_cancel(w, p) end
        return
      end
      on_select(w, p, id or label, label)
    end),
  }, pane)
end

local function open_prompt(window, pane, description, on_submit)
  window:perform_action(act.PromptInputLine {
    description = description,
    action = act_cb(function(w, p, line)
      if line == nil then return end
      on_submit(w, p, line)
    end),
  }, pane)
end

------------------------------------------------------------
-- 3.5 标签栏 / 标题栏跟随主题配色
------------------------------------------------------------
-- Gogh 系列配色（含 Everforest Dark (Gogh)）只有终端 ANSI 色，没有 tab_bar /
-- window_frame 小节，WezTerm 会退回内置中性灰，看起来和主题不是一套。
-- 这里用主题的 background / foreground 推导出标签栏与标题栏配色。

local function hex_to_rgb(hex)
  if type(hex) ~= 'string' then return nil end
  local h = hex:gsub('#', '')
  if #h == 3 then
    h = h:sub(1, 1):rep(2) .. h:sub(2, 2):rep(2) .. h:sub(3, 3):rep(2)
  end
  if #h ~= 6 then return nil end
  local r = tonumber(h:sub(1, 2), 16)
  local g = tonumber(h:sub(3, 4), 16)
  local b = tonumber(h:sub(5, 6), 16)
  if not (r and g and b) then return nil end
  return r, g, b
end

local function rgb_to_hex(r, g, b)
  local function part(v)
    v = math.floor((v or 0) + 0.5)
    if v < 0 then v = 0 end
    if v > 255 then v = 255 end
    return string.format('%02x', v)
  end
  return '#' .. part(r) .. part(g) .. part(b)
end

-- t = 0 取 a，t = 1 取 b
local function mix_color(a, b, t)
  local ar, ag, ab = hex_to_rgb(a)
  local br, bgc, bb = hex_to_rgb(b)
  if not (ar and br) then return a end
  local k = t or 0.5
  return rgb_to_hex(ar + (br - ar) * k, ag + (bgc - ag) * k, ab + (bb - ab) * k)
end

-- 取主题的底色 / 前景色，并推导出整套“同一色相”的层次色
local function theme_shades(scheme_name)
  local ok, schemes = pcall(function() return wezterm.color.get_builtin_schemes() end)
  if not ok or type(schemes) ~= 'table' then return nil end
  local name = scheme_name
  if type(schemes[name]) ~= 'table' then name = DEFAULT_SETTINGS.color_scheme end
  local sc = schemes[name]
  if type(sc) ~= 'table' then return nil end

  local bg = type(sc.background) == 'string' and sc.background or '#2d353b'
  local fg = type(sc.foreground) == 'string' and sc.foreground or '#d3c6aa'
  return {
    scheme = sc,
    name = name,
    bg = bg,
    fg = fg,
    bar_bg = mix_color(bg, '#000000', 0.20), -- 顶部条比终端底色略深（相当于主题的 bg_dim），形成层次
    bar_fg = mix_color(fg, bg, 0.30), -- 非当前标签文字：柔化但不糊
    dim_fg = mix_color(fg, bg, 0.55), -- 新建按钮等次要元素
    hover_bg = mix_color(bg, fg, 0.12), -- 悬停底色：同色相浅一档
    border_on = mix_color(bg, fg, 0.20),
    border_off = mix_color(bg, fg, 0.10),
  }
end

-- 状态栏每秒刷新，get_builtin_schemes() 会构造上千套配色，必须按方案名缓存
local shades_cache = { name = nil, value = nil }
local function cached_shades(scheme_name)
  if shades_cache.name ~= scheme_name then
    shades_cache.name = scheme_name
    shades_cache.value = theme_shades(scheme_name)
  end
  return shades_cache.value
end

-- colors（终端调色板 + 标签栏）：注意 colors 里只接受 Palette 字段，
-- window_frame 不是 Palette 字段，必须走 config.window_frame。
local function themed_colors(scheme_name)
  local s = theme_shades(scheme_name)
  if not s then return nil end

  local colors = {}
  for k, v in pairs(s.scheme) do colors[k] = v end

  colors.tab_bar = {
    background = s.bar_bg,
    -- 当前标签用终端底色，视觉上和下方内容连成一体
    active_tab = { bg_color = s.bg, fg_color = s.fg, intensity = 'Bold' },
    inactive_tab = { bg_color = s.bar_bg, fg_color = s.bar_fg },
    inactive_tab_hover = { bg_color = s.hover_bg, fg_color = s.fg },
    new_tab = { bg_color = s.bar_bg, fg_color = s.dim_fg },
    new_tab_hover = { bg_color = s.hover_bg, fg_color = s.fg },
  }

  return colors
end

-- 窗口标题条 / 集成按钮（config.window_frame）
local function themed_window_frame(scheme_name)
  local s = theme_shades(scheme_name)
  if not s then return nil end
  return {
    active_titlebar_bg = s.bar_bg,
    inactive_titlebar_bg = s.bar_bg,
    active_titlebar_fg = s.fg,
    inactive_titlebar_fg = s.bar_fg,
    active_titlebar_border_bottom = s.border_on,
    inactive_titlebar_border_bottom = s.border_off,
    button_bg = s.bar_bg,
    button_fg = s.bar_fg,
    button_hover_bg = s.hover_bg,
    button_hover_fg = s.fg,
  }
end

-- 把设置即时应用到当前窗口（不重启、不重载）
local function window_overrides()
  local ov = {
    font_size = settings.font_size,
    window_background_opacity = settings.window_background_opacity,
    text_background_opacity = settings.text_background_opacity,
    hide_tab_bar_if_only_one_tab = settings.hide_tab_bar_if_only_one_tab,
  }
  -- 标签最小宽度：0 时下发 16（= WezTerm 默认值），这样“改回不设置”也能立刻退回去
  local tmin = tonumber(settings.tab_min_width) or 0
  ov.tab_max_width = math.max(16, math.floor(tmin))
  local colors = themed_colors(settings.color_scheme)
  if colors then
    ov.colors = colors
  else
    ov.color_scheme = settings.color_scheme
  end
  local frame = themed_window_frame(settings.color_scheme)
  if frame then
    ov.window_frame = frame
  end
  -- 空串表示“不设背景图”，这样清空背景图也能靠一次下发完成
  ov.window_background_image = settings.background_image or ''
  -- 快捷键改动也要即时生效（改绑后不用重载）
  if all_keys then ov.keys = all_keys() end
  return ov
end

-- 把当前 settings 即时下发到窗口（即时预览）；只调用一次，避免清空+设置两次重载造成的闪烁
local function apply_window_overrides(window)
  local ok = pcall(function() window:set_config_overrides(window_overrides()) end)
  if not ok then
    -- 兜底：万一 colors / window_frame 这层没被接受，至少保证主题色是对的
    pcall(function()
      window:set_config_overrides {
        color_scheme = settings.color_scheme,
        font_size = settings.font_size,
        window_background_opacity = settings.window_background_opacity,
        text_background_opacity = settings.text_background_opacity,
      }
    end)
  end
end

------------------------------------------------------------
-- 4. SSH：连接 / 新增 / 编辑 / 删除 / 导入 ssh config
------------------------------------------------------------
local UI = {}

local function connect_host(window, pane, h, new_window)
  local args = ssh_argv(h)
  local title = (h.name ~= '' and h.name) or h.host
  if new_window then
    window:perform_action(act.SpawnCommandInNewWindow { args = args }, pane)
  else
    window:perform_action(act.SpawnCommandInNewTab { args = args }, pane)
    pcall(function() window:active_tab():set_title(title) end)
  end
end

local function parse_target(line)
  line = line:gsub('%s+', '')
  if line == '' then return nil end
  local user, rest = line:match('^([^@]+)@(.+)$')
  if not rest then
    user = settings.ssh_default_user
    rest = line
  end
  local host, port = rest:match('^([^:]+):(%d+)$')
  if not host then
    host = rest
    port = 22
  end
  return user, host, tonumber(port) or 22
end

local function add_host_flow(window, pane, edit_index)
  local hosts = load_hosts()
  local editing = edit_index and hosts[edit_index] or nil
  local hint = editing and string.format('（当前：%s）', host_label(editing)) or ''
  open_prompt(window, pane, '第 1/3 步 · 主机名称（显示用，可留空直接回车）' .. hint, function(w, p, name)
    open_prompt(w, p, '第 2/3 步 · 用户名@主机地址:端口，例如 root@192.168.1.10:22', function(w2, p2, target)
      local user, host, port = parse_target(target)
      if not host then
        notify(w2, '地址格式不正确，已取消')
        return
      end
      open_prompt(w2, p2, '第 3/3 步 · 私钥路径（可留空，走 ssh-agent / 密码登录）', function(w3, p3, key)
        local list = load_hosts()
        local entry = {
          name = name,
          user = user,
          host = host,
          port = port,
          identity = (key ~= '' and key:gsub('^~', wezterm.home_dir)) or '',
        }
        if editing then
          list[edit_index] = entry
        else
          list[#list + 1] = entry
        end
        if save_hosts(list) then
          notify(w3, (editing and '已更新：' or '已保存：') .. host_label(entry))
        else
          notify(w3, '写入失败：' .. HOSTS_FILE)
        end
        UI.ssh(w3, p3)
      end)
    end)
  end)
end

-- 应用设置会重新下发 config overrides，WezTerm 会先关掉当前浮层；
-- 如果紧接着同步重开菜单，就会和这个“关闭”抢跑，表现为「确认一次就退出设置」。
-- 统一延后一小段时间再重开，既能继续停留，也能看到数值已更新。
local function reopen_menu(window, pane, fn, delay)
  local w, p = window, pane
  wezterm.time.call_after(delay or 0.03, function()
    local ok, err = pcall(fn, w, p)
    if not ok then
      wezterm.log_error('reopen_menu failed: ' .. tostring(err))
    end
  end)
end

-- 退出设置中心：有改动就先问是否保存（即时预览的收尾）
local function exit_settings(window, pane, reopen_fn)
  if not settings_dirty() then return end
  local fmts = function(w, p)
    open_menu(w, p, '设置已按预览生效，是否保存？', {
      { id = 'save', label = '› 保存修改并退出' },
      { id = 'discard', label = '› 放弃修改并退出（恢复原设置）' },
      { id = 'resume', label = '› 继续调整（先不保存）' },
    }, function(w2, p2, id)
      if id == 'save' then
        -- 窗口大小只能靠“重载配置”下发到新窗口，其它项即时预览已经生效
        local size_changed = (settings.initial_cols ~= saved_settings.initial_cols)
          or (settings.initial_rows ~= saved_settings.initial_rows)
        if save_settings(w2) then
          if size_changed then
            notify(w2, string.format('设置已保存 · 新开的窗口按 %d × %d 打开',
              settings.initial_cols, settings.initial_rows))
            pcall(function() w2:perform_action(act.ReloadConfiguration, p2) end)
          else
            notify(w2, '设置已保存')
          end
        end
      elseif id == 'discard' then
        local had_image = settings.background_image
        revert_settings()
        apply_window_overrides(w2)
        if had_image ~= settings.background_image then
          notify(w2, '已恢复原设置（背景图需重载配置才完全还原）')
        else
          notify(w2, '已恢复原设置')
        end
      elseif id == 'resume' then
        reopen_menu(w2, p2, reopen_fn, 0)
      end
    end)
  end
  reopen_menu(window, pane, fmts, 0.03)
end

-- 鼠标误触保护：WezTerm 内置选择框在“点浮层外面”和“按 Esc”时给的回调是同一个
-- （都是空选择），无法区分。所以所有二级页在这个回调里只做一件事：原样重开本页，
-- 误点鼠标不会退出设置、不会跳走、也不会丢改动。要回上一级用列表里的「‹ 返回…」。
local function settings_cancel(reopen_fn)
  return function(w, p)
    reopen_menu(w, p, reopen_fn, 0.02)
  end
end

-- 只有设置中心首页的空选择才是“退出设置”（有改动会先问是否保存）
local function settings_exit(reopen_fn)
  return function(w, p)
    exit_settings(w, p, reopen_fn)
  end
end

local function import_ssh_config(window, pane)
  local path = wezterm.home_dir .. '/.ssh/config'
  local data = read_file(path)
  if not data then
    notify(window, '没有找到 ' .. path)
    return
  end
  local hosts = load_hosts()
  local seen = {}
  for _, h in ipairs(hosts) do seen[h.host] = true end
  local cur, added = nil, 0
  for line in (data .. '\n'):gmatch('([^\n]*)\n') do
    line = line:gsub('#.*$', '')
    local key, value = line:match('^%s*([%w_]+)%s+(.+)$')
    if key then
      key = key:lower()
      value = value:gsub('%s+$', '')
      if key == 'host' then
        local alias = value:match('^(%S+)')
        if alias and alias ~= '*' and not alias:match('[%*%?]') and not seen[alias] then
          cur = { name = alias, user = settings.ssh_default_user, host = alias, port = 22, identity = '' }
          hosts[#hosts + 1] = cur
          seen[alias] = true
          added = added + 1
        else
          cur = nil
        end
      elseif cur then
        if key == 'hostname' then
          cur.host = value
        elseif key == 'user' then
          cur.user = value
        elseif key == 'port' then
          cur.port = tonumber(value) or 22
        elseif key == 'identityfile' then
          cur.identity = value:gsub('^~', wezterm.home_dir)
        end
      end
    end
  end
  if added > 0 and save_hosts(hosts) then
    notify(window, string.format('已导入 %d 台主机', added))
  else
    notify(window, '没有新的主机可导入')
  end
  UI.ssh(window, pane)
end

function UI.ssh(window, pane)
  local hosts = load_hosts()
  local choices = {}
  for i, h in ipairs(hosts) do
    choices[#choices + 1] = { id = 'host:' .. i, label = '› ' .. host_label(h) }
  end
  choices[#choices + 1] = { id = 'add', label = '› 新增 SSH 主机' }
  choices[#choices + 1] = { id = 'import', label = '› 从 ~/.ssh/config 导入' }
  choices[#choices + 1] = { id = 'quick', label = '› 快速连接（user@host:port，不保存）' }
  choices[#choices + 1] = { id = 'back', label = '‹ 返回设置中心' }

  open_menu(window, pane, 'SSH 主机管理 · 共 ' .. #hosts .. ' 台', choices, function(w, p, id)
    if id == 'back' then
      UI.home(w, p)
    elseif id == 'add' then
      add_host_flow(w, p, nil)
    elseif id == 'import' then
      import_ssh_config(w, p)
    elseif id == 'quick' then
      open_prompt(w, p, '快速连接 · 输入 user@host:port', function(w2, p2, line)
        local user, host, port = parse_target(line)
        if host then
          connect_host(w2, p2, { name = host, user = user, host = host, port = port, identity = '' }, false)
        else
          notify(w2, '地址格式不正确')
        end
      end)
    else
      local idx = tonumber(id:match('^host:(%d+)$'))
      local h = idx and hosts[idx]
      if not h then return end
      open_menu(w, p, '› ' .. host_label(h), {
        { id = 'connect', label = '› 在新标签中连接' },
        { id = 'connect_win', label = '› 在新窗口中连接' },
        { id = 'edit', label = '› 编辑' },
        { id = 'copy', label = '› 复制一条（便于改端口/前缀）' },
        { id = 'delete', label = '› 删除' },
        { id = 'back', label = '‹ 返回主机列表' },
      }, function(w2, p2, action)
        if action == 'connect' then
          connect_host(w2, p2, h, false)
        elseif action == 'connect_win' then
          connect_host(w2, p2, h, true)
        elseif action == 'edit' then
          add_host_flow(w2, p2, idx)
        elseif action == 'copy' then
          local list = load_hosts()
          list[#list + 1] = { name = h.name .. ' 副本', user = h.user, host = h.host, port = h.port, identity = h.identity }
          save_hosts(list)
          notify(w2, '已复制，可在列表中编辑')
          UI.ssh(w2, p2)
        elseif action == 'delete' then
          local list = load_hosts()
          table.remove(list, idx)
          save_hosts(list)
          notify(w2, '已删除：' .. host_label(h))
          UI.ssh(w2, p2)
        else
          UI.ssh(w2, p2)
        end
      end, nil, settings_cancel(UI.ssh))
    end
  end, nil, settings_cancel(UI.ssh))
end

------------------------------------------------------------
-- 5. 外观 / 行为 / 标签页 / 帮助
------------------------------------------------------------
local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

-- 标签最小宽度：预设档位（行序写死）+ 显示文案（外观页和页内都要用，所以提前定义）
local TAB_MIN_WIDTHS = { 6, 8, 10, 12, 16, 20 }

local function tab_min_width_text()
  local v = tonumber(settings.tab_min_width) or 0
  if v <= 0 then return '默认（不设置）' end
  return string.format('%d 格', v)
end

-- 外观相关的每一项做成“专属页”，页内第一行放最常用的动作（浮层重开时光标必在第一行，
-- 这版没有预设选中项参数）。所有页面的行序写死，任何调整都不重排。
local function fmt_num(v) return string.format('%g', v) end
local function fmt_alpha(v) return string.format('%.2f', v) end

------------------------------------------------------------
-- 外观：字体大小 / 不透明度（两层：外观页 → 该项页）
------------------------------------------------------------
function UI.font_size(window, pane)
  local cur = settings.font_size
  local up_v = clamp(cur + 1, 6, 40)
  local down_v = clamp(cur - 1, 6, 40)
  open_menu(window, pane, '字体大小 · 当前 ' .. fmt_num(cur), {
    { id = 'up', label = '› 放大一档（' .. fmt_num(cur) .. ' → ' .. fmt_num(up_v) .. '）' },
    { id = 'down', label = '› 缩小一档（' .. fmt_num(cur) .. ' → ' .. fmt_num(down_v) .. '）' },
    { id = 'reset', label = '› 重置为 ' .. fmt_num(DEFAULT_SETTINGS.font_size) },
    { id = 'back', label = '‹ 返回外观设置' },
  }, function(w, p, id)
    if id == 'back' then return UI.appearance(w, p) end
    if id == 'up' then
      settings.font_size = up_v
    elseif id == 'down' then
      settings.font_size = down_v
    else
      settings.font_size = DEFAULT_SETTINGS.font_size
    end
    apply_window_overrides(w)
    reopen_menu(w, p, UI.font_size, 0.03)
  end, nil, settings_cancel(UI.font_size))
end

function UI.opacity(window, pane)
  local function calc(d)
    return clamp(math.floor((settings.window_background_opacity + d) * 100 + 0.5) / 100, 0.30, 1.0)
  end
  local cur = settings.window_background_opacity
  local up_v, down_v = calc(0.05), calc(-0.05)
  open_menu(window, pane, '窗口不透明度 · 当前 ' .. fmt_alpha(cur), {
    { id = 'up', label = '› 更实一档（' .. fmt_alpha(cur) .. ' → ' .. fmt_alpha(up_v) .. '）' },
    { id = 'down', label = '› 更透一档（' .. fmt_alpha(cur) .. ' → ' .. fmt_alpha(down_v) .. '）' },
    { id = 'reset', label = '› 重置为 ' .. fmt_alpha(DEFAULT_SETTINGS.window_background_opacity) },
    { id = 'back', label = '‹ 返回外观设置' },
  }, function(w, p, id)
    if id == 'back' then return UI.appearance(w, p) end
    if id == 'up' then
      settings.window_background_opacity = up_v
    elseif id == 'down' then
      settings.window_background_opacity = down_v
    else
      settings.window_background_opacity = DEFAULT_SETTINGS.window_background_opacity
    end
    apply_window_overrides(w)
    reopen_menu(w, p, UI.opacity, 0.03)
  end, nil, settings_cancel(UI.opacity))
end

function UI.background(window, pane)
  open_menu(window, pane, '背景图 · ' .. (settings.background_image == '' and '未设置' or settings.background_image), {
    { id = 'set', label = '› 设置 / 更换背景图…' },
    { id = 'clear', label = '› 清除背景图' },
    { id = 'back', label = '‹ 返回外观设置' },
  }, function(w, p, id)
    if id == 'back' then return UI.appearance(w, p) end
    if id == 'clear' then
      settings.background_image = ''
      apply_window_overrides(w)
      return reopen_menu(w, p, UI.background, 0.03)
    end
    open_prompt(w, p, '背景图路径（留空回车 = 取消）', function(w2, p2, path)
      if path ~= '' then
        path = path:gsub('"', ''):gsub('^~', wezterm.home_dir)
        if file_exists(path) then
          settings.background_image = path
          apply_window_overrides(w2)
        else
          notify(w2, '文件不存在：' .. path)
        end
      end
      reopen_menu(w2, p2, UI.background, 0)
    end)
  end, nil, settings_cancel(UI.background))
end
-- 默认窗口大小：WezTerm 没有“改当前窗口尺寸”的 API（win32 窗口尺寸由系统管），
-- 所以这里改的是 initial_cols / initial_rows，只对之后新开的窗口生效。
-- 行序写死，任何调整都不重排。
local WINDOW_SIZES = {
  { 120, 30 },
  { 140, 30 },
  { 160, 40 },
  { 180, 48 },
  { 200, 55 },
}

local function size_text(c, r) return string.format('%d × %d', c, r) end

function UI.window_size(window, pane)
  local cur_c, cur_r = settings.initial_cols, settings.initial_rows
  local choices = {}
  for _, sz in ipairs(WINDOW_SIZES) do
    local is_cur = (sz[1] == cur_c and sz[2] == cur_r)
    local is_def = (sz[1] == DEFAULT_SETTINGS.initial_cols and sz[2] == DEFAULT_SETTINGS.initial_rows)
    choices[#choices + 1] = {
      id = string.format('size::%d::%d', sz[1], sz[2]),
      label = (is_cur and '● ' or '○ ') .. size_text(sz[1], sz[2]) .. (is_def and '（默认）' or ''),
    }
  end
  choices[#choices + 1] = { id = 'custom', label = '› 自定义大小（输入 宽 × 高）…' }
  choices[#choices + 1] = { id = 'back', label = '‹ 返回外观设置' }

  local function apply(w, p, c, r)
    settings.initial_cols = c
    settings.initial_rows = r
    notify(w, '默认窗口大小 ' .. size_text(c, r) .. '：保存后新开的窗口按这个尺寸')
    reopen_menu(w, p, UI.window_size, 0.02)
  end

  open_menu(window, pane,
    '默认窗口大小 · 当前 ' .. size_text(cur_c, cur_r) .. '（对新开的窗口生效）', choices,
    function(w, p, id)
      if id == 'back' then return UI.appearance(w, p) end
      if id == 'custom' then
        open_prompt(w, p,
          '输入 宽 × 高（当前 ' .. size_text(cur_c, cur_r) .. '，例如 160x40；留空 = 取消）',
          function(w2, p2, line)
            local a, b = tostring(line):match('^%s*(%d+)%s*[xX×*%s]%s*(%d+)%s*$')
            local c, r = tonumber(a), tonumber(b)
            if not c or not r then
              notify(w2, '没看懂这个尺寸，示例：160x40')
              return reopen_menu(w2, p2, UI.window_size, 0.02)
            end
            c, r = clamp(c, 40, 500), clamp(r, 10, 200)
            apply(w2, p2, c, r)
          end)
        return
      end
      local c, r = id:match('^size::(%d+)::(%d+)$')
      if c then apply(w, p, tonumber(c), tonumber(r)) end
    end, '↑↓ 选择 · Enter 确认 · 只影响之后新开的窗口 · h 返回', settings_cancel(UI.window_size))
end

function UI.appearance(window, pane)
  open_menu(window, pane, '外观设置（改动即时预览；「返回」逐级退出）', {
    { id = 'font', label = '› 字体大小：' .. string.format('%g', settings.font_size) },
    { id = 'opacity', label = '› 窗口不透明度：' .. string.format('%.2f', settings.window_background_opacity) },
    { id = 'theme', label = '› 主题配色：' .. settings.color_scheme },
    { id = 'bg', label = '› 背景图：' .. (settings.background_image == '' and '未设置' or settings.background_image) },
    { id = 'size', label = '› 窗口大小：' .. size_text(settings.initial_cols, settings.initial_rows) .. '（新窗口）' },
    { id = 'minw', label = '› 标签最小宽度：' .. tab_min_width_text() },
    { id = 'back', label = '‹ 返回设置中心' },
  }, function(w, p, id)
    if id == 'font' then
      return UI.font_size(w, p)
    elseif id == 'opacity' then
      return UI.opacity(w, p)
    elseif id == 'theme' then
      return UI.theme(w, p)
    elseif id == 'bg' then
      return UI.background(w, p)
    elseif id == 'size' then
      return UI.window_size(w, p)
    elseif id == 'minw' then
      return UI.tab_min_width(w, p)
    end
    return UI.home(w, p)
  end, nil, settings_cancel(UI.appearance))
end

-- 主题：选中即预览，留在配色列表里接着比对；列表按名称排序，顺序永远不动
function UI.theme(window, pane)
  local choices = { { id = 'back', label = '‹ 返回外观设置' } }
  local ok, schemes = pcall(function() return wezterm.color.get_builtin_schemes() end)
  if ok and type(schemes) == 'table' then
    local names = {}
    for name in pairs(schemes) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
      choices[#choices + 1] = {
        id = 'scheme::' .. name,
        label = (name == settings.color_scheme and '● ' or '○ ') .. name,
      }
    end
  end

  open_menu(window, pane, '主题配色（选中即时预览；「返回」逐级退出）', choices, function(w, p, id)
    if id == 'back' then return UI.appearance(w, p) end
    local name = id:match('^scheme::(.+)$')
    if not name then return end
    settings.color_scheme = name
    apply_window_overrides(w)
    reopen_menu(w, p, UI.theme, 0.03)
  end, '按 / 输入关键词模糊过滤 · ↑↓ 选择 · Enter / 左键 确认', settings_cancel(UI.theme))
end

function UI.behavior(window, pane)
  open_menu(window, pane, '行为设置（改动即时预览；「返回」逐级退出）', {
    { id = 'hide_bar', label = '› 单标签时隐藏标签栏：' .. (settings.hide_tab_bar_if_only_one_tab and '开' or '关') },
    { id = 'confirm', label = '› 关闭窗口时确认：' .. (settings.window_close_confirmation == 'AlwaysPrompt' and '开' or '关') },
    { id = 'shell', label = '› 默认 Shell：' .. settings.default_shell },
    { id = 'user', label = '› SSH 默认用户名：' .. settings.ssh_default_user },
    { id = 'back', label = '‹ 返回设置中心' },
  }, function(w, p, id)
    if id == 'hide_bar' then
      settings.hide_tab_bar_if_only_one_tab = not settings.hide_tab_bar_if_only_one_tab
      apply_window_overrides(w)
    elseif id == 'confirm' then
      local on = settings.window_close_confirmation == 'AlwaysPrompt'
      settings.window_close_confirmation = on and 'NeverPrompt' or 'AlwaysPrompt'
      notify(w, '这一项需要重载配置后才真正生效')
    elseif id == 'shell' then
      open_prompt(w, p, '默认 Shell 可执行文件路径（如 C:/Program Files/PowerShell/7/pwsh.exe）', function(w2, p2, line)
        line = line:gsub('^"', ''):gsub('"$', '')
        if line ~= '' then
          settings.default_shell = line
          notify(w2, '已记录，保存后对新标签生效')
        end
        reopen_menu(w2, p2, UI.behavior, 0)
      end)
      return
    elseif id == 'user' then
      open_prompt(w, p, 'SSH 默认用户名（新增主机时使用）', function(w2, p2, line)
        if line ~= '' then settings.ssh_default_user = line end
        reopen_menu(w2, p2, UI.behavior, 0)
      end)
      return
    else
      return UI.home(w, p)
    end
    reopen_menu(w, p, UI.behavior, 0.03)
  end, nil, settings_cancel(UI.behavior))
end
-- 取标签当前标题（显式重命名优先，其次取活动窗格标题）
local function tab_title_of(tab)
  local title = ''
  pcall(function()
    if type(tab.tab_title) == 'string' and #tab.tab_title > 0 then
      title = tab.tab_title
    end
    if title == '' then
      local panes = tab.panes
      local pane = panes and panes[1]
      if pane and type(pane.title) == 'string' then title = pane.title end
      if title == '' and type(tab.active_pane) == 'table' and type(tab.active_pane.title) == 'string' then
        title = tab.active_pane.title
      end
    end
  end)
  return title
end

-- 标签最小宽度：WezTerm 没有这个选项，tab 的宽度跟着标题文本走，
-- 所以唯一能“撑宽”的办法就是把标题用空格补到指定格数。返回 nil = 不接管，
-- 由 WezTerm 自己算（所以“不设置”时观感和软件原样完全一致）。
wezterm.on('format-tab-title', function(tab, tabs, panes, cfg, hover, max_width)
  local min_w = tonumber(settings.tab_min_width) or 0
  if min_w <= 0 then return nil end
  local title = tab_title_of(tab)
  if title == '' then title = ' ' end
  local cap = math.floor(min_w)
  if type(max_width) == 'number' and max_width > 0 then cap = math.min(cap, math.floor(max_width)) end
  if cap <= 0 then return title end
  if dw(title) > cap then
    local ok, cut = pcall(function() return wezterm.truncate_right(title, cap) end)
    if ok and type(cut) == 'string' and cut ~= '' then title = cut end
  end
  return pad_dw(title, cap)
end)

-- 标签最小宽度：预设在档位上一格一格走，行序写死（入口在外观设置里）
function UI.tab_min_width(window, pane)
  local cur = tonumber(settings.tab_min_width) or 0
  local choices = {
    { id = 'default', label = (cur <= 0 and '● ' or '○ ') .. '默认（不设置，标题多宽就多宽）' },
  }
  for _, wd in ipairs(TAB_MIN_WIDTHS) do
    choices[#choices + 1] = {
      id = 'w::' .. wd,
      label = (cur == wd and '● ' or '○ ') .. wd .. ' 格',
    }
  end
  choices[#choices + 1] = { id = 'custom', label = '› 自定义宽度（输入格数）…' }
  choices[#choices + 1] = { id = 'back', label = '‹ 返回外观设置' }

  local function apply(w, p, v)
    settings.tab_min_width = v
    apply_window_overrides(w)
    notify(w, '标签最小宽度 ' .. tab_min_width_text())
    reopen_menu(w, p, UI.tab_min_width, 0.02)
  end

  open_menu(window, pane,
    '标签最小宽度 · 当前 ' .. tab_min_width_text() .. '（标题短时用空格撑到这么宽）',
    choices, function(w, p, id)
      if id == 'back' then return UI.appearance(w, p) end
      if id == 'default' then return apply(w, p, 0) end
      if id == 'custom' then
        open_prompt(w, p, '标签最小宽度（格数，4–40；留空回车 = 不设置）', function(w2, p2, line)
          line = (line or ''):gsub('%s', '')
          if line == '' then
            return apply(w2, p2, 0)
          end
          local n = tonumber(line)
          if not n then
            notify(w2, '没看懂这个格数，示例：12')
            return reopen_menu(w2, p2, UI.tab_min_width, 0)
          end
          return apply(w2, p2, clamp(math.floor(n), 4, 40))
        end)
        return
      end
      local wd = id:match('^w::(%d+)$')
      if wd then apply(w, p, tonumber(wd)) end
    end, '↑↓ 选择 · Enter 确认 · h 返回', settings_cancel(UI.tab_min_width))
end

-- [1] 若写成 'bind:xxx'，则显示里用的是“快捷键配置”里的当前值
local SHORTCUTS = {
  { 'bind:split_right', '向右分屏（左右各一半）' },
  { 'Ctrl+Shift+\\（即 Ctrl+Shift+|）', '向右分屏的兜底写法（键盘布局不同也能用）' },
  { 'bind:split_down', '向下分屏（上下各一半）' },
  { 'bind:pane_menu', '窗格菜单（分屏 / 换位 / 缩放 / 关闭）' },
  { '鼠标中键单击窗格', '同上，窗格菜单' },
  { 'Ctrl+Shift+方向键', '在窗格之间切换焦点' },
  { 'Ctrl+Shift+Alt+方向键', '调整当前窗格大小' },
  { 'bind:swap_pane', '交换窗格位置（可视化选目标）' },
  { 'Ctrl+Shift+Alt+R', '轮换所有窗格位置' },
  { 'Ctrl+Shift+Z', '当前窗格最大化 / 还原' },
  { 'bind:ssh', 'SSH 主机管理' },
  { 'bind:settings', '打开设置中心（UI 配置）' },
  { 'Ctrl+Shift+单击', '同上，点窗口里任意位置打开设置中心' },
  { 'bind:rename_tab', '重命名当前标签' },
  { 'Ctrl+Shift+T / Ctrl+Shift+W', '新建标签 / 关闭标签' },
  { 'Ctrl+Shift+L', '打开启动器（含 SSH 主机列表）' },
  { 'Ctrl+Shift+F', '在回滚区搜索' },
  { 'bind:reload', '重载配置' },
  { '右键单击 / Ctrl+Shift+V', '粘贴' },
  { '── 设置浮层内（默认） ──', '' },
  { '↑ ↓ / PgUp PgDn', '上下移动光标（光标停在原项，不会跳回第一行）' },
  { '数字 1-9 或字母', '直接跳到该序号对应的项（跳过 h / l / g）' },
  { 'Enter（或鼠标左键）', '进入下一级 / 执行当前项' },
  { 'h', '返回上一级（最顶层 = 退出设置，有改动会先问是否保存）' },
  { 'Esc', '取消本次选择；在设置中心顶层 = 退出' },
  { '── vim 键菜单开启时 ──', '在「快捷键配置」里切换' },
  { 'j / k（也认 ↑ ↓）', '上下移动光标' },
  { 'gg / G', '跳到本页顶部 / 底部' },
  { 'l（也认 Enter →）', '进入下一级 / 执行当前项' },
  { 'h（也认 ←）', '返回上一级' },
  { '数字 1-9', '光标跳到第 N 项（只移动，l 才执行）' },
  { 'q / Esc', '取消（误触保护和退出确认照旧）' },
}

function UI.keys(window, pane)
  local choices = { { id = 'back', label = '‹ 返回设置中心' } }
  for i, item in ipairs(SHORTCUTS) do
    local key = item[1]
    local bid = key:match('^bind:(.+)$')
    if bid then key = bind_display(bid) end
    choices[#choices + 1] = { id = 'k:' .. i, label = string.format('%-24s %s', key, item[2]) }
  end
  open_menu(window, pane, '快捷键一览 · 点任意项关闭', choices, function(w, p)
    UI.home(w, p)
  end, nil, settings_cancel(UI.keys))
end

-- 使用说明：纯文字条目，点任意一行即关闭回到设置中心
local GUIDE = {
  '分屏 · 左右：Ctrl+Shift+\\ 或 Ctrl+Shift+D ／ 上下：Ctrl+Shift+Enter',
  '分屏菜单：鼠标中键单击窗格，或 Ctrl+Shift+Space（含顶格分屏）',
  '换位：Ctrl+Shift+O 后点目标窗格 ／ 轮换：Ctrl+Shift+Alt+R',
  '缩放：Ctrl+Shift+Z 最大化或还原当前窗格',
  '拖拽说明：WezTerm 无拖拽分屏 API，用上面的方式等效替代',
  'SSH：Ctrl+Shift+S，主机存于 ~/.config/wezterm/ssh_hosts.lua',
  '标签：F2 重命名 ／ Ctrl+Shift+T 新建 ／ Ctrl+Shift+W 关闭',
  '设置中心第一层：n 新建标签 ／ r 重命名 ／ x 关闭 ／ d 导航 ／ i 关于',
  '设置中心：Ctrl+, ／ Ctrl+Shift+单击 ／ 标签栏 + 按钮右键或中键',
  '列表内：↑↓ 移动，数字/字母直选，Enter 进入，h 返回上一级',
  '想要 l / gg / G：快捷键配置 → 打开「vim 键菜单」',
  '所有黑字键位都能在「快捷键配置」里改，可一键恢复默认',
  '配置文件：~/.config/wezterm/wezterm.lua（改完按 Ctrl+Shift+Alt+L 重载）',
  '本机数据：settings.lua（外观行为 + 自定义键位）、ssh_hosts.lua（主机列表）',
}

function UI.guide(window, pane)
  local choices = { { id = 'back', label = '‹ 返回设置中心' } }
  for i, line in ipairs(GUIDE) do
    choices[#choices + 1] = { id = 'g:' .. i, label = line }
  end
  open_menu(window, pane, '使用说明 · 点击任意行关闭', choices, function(w, p)
    UI.home(w, p)
  end, nil, settings_cancel(UI.guide))
end

-- 快捷键配置：改的是全局键位，改完立即下发（不写盘，退出设置时确认保存）
function UI.shortcuts(window, pane)
  local choices = {}
  -- 名字右补空格，键值对齐成一列，看着像张表，不像一锅粥
  local name_w = dw('vim 键菜单')
  for _, spec in ipairs(BIND_SPECS) do
    if dw(spec.label) > name_w then name_w = dw(spec.label) end
  end
  for _, spec in ipairs(BIND_SPECS) do
    choices[#choices + 1] = {
      id = 'bind::' .. spec.id,
      label = '› ' .. pad_dw(spec.label, name_w) .. '  ' .. bind_display(spec.id),
    }
  end
  choices[#choices + 1] = { id = 'reset', label = '› ' .. pad_dw('一键恢复默认快捷键', name_w) }
  choices[#choices + 1] = {
    id = 'vimmenu',
    label = '› ' .. pad_dw('vim 键菜单', name_w) .. '  '
      .. (settings.vim_menu and '开启（j/k · l · h · gg/G）' or '关闭'),
  }
  choices[#choices + 1] = { id = 'back', label = '‹ 返回设置中心' }

  open_menu(window, pane, '快捷键配置（改完立即生效）', choices, function(w, p, id)
    if id == 'back' then return UI.home(w, p) end
    if id == 'vimmenu' then
      settings.vim_menu = not settings.vim_menu
      notify(w, 'vim 键菜单已' .. (settings.vim_menu and '开启（再打开设置就是新操作方式）' or '关闭'))
      return reopen_menu(w, p, UI.shortcuts, 0.02)
    end
    if id == 'reset' then
      clear_binds()
      apply_window_overrides(w)
      notify(w, '已恢复默认快捷键')
      return reopen_menu(w, p, UI.shortcuts, 0.02)
    end
    local bid = id:match('^bind::(.+)$')
    if not bid then return end
    local name = bid
    for _, spec in ipairs(BIND_SPECS) do
      if spec.id == bid then name = spec.label end
    end
    open_prompt(w, p, name .. ' 的新快捷键，如 CTRL+SHIFT+D 或 F5（留空 = 取消）', function(w2, p2, line)
      if line == '' then return reopen_menu(w2, p2, UI.shortcuts, 0.02) end
      local parsed, err = parse_bind(line)
      if not parsed then
        notify(w2, '没改成：' .. tostring(err))
      else
        set_bind(bid, parsed.mods .. '|' .. parsed.key)
        apply_window_overrides(w2)
        notify(w2, name .. ' → ' .. bind_display(bid))
      end
      reopen_menu(w2, p2, UI.shortcuts, 0.02)
    end)
  end, '↑↓ 选择 · Enter 修改 · 每项可直接按数字键 · h 返回', settings_cancel(UI.shortcuts))
end

function UI.home(window, pane)
  open_menu(window, pane, 'WezTerm 设置', {
    -- 排布规矩：先全是“数字序号”的行，再把“字母快捷键”的行按顺序放在后面
    { id = 'ssh', label = '› SSH 主机管理' },
    { id = 'appearance', label = '› 外观（主题 / 字体 / 透明度 / 背景图）' },
    { id = 'behavior', label = '› 行为（标签栏 / 关闭确认 / 默认 Shell）' },
    { id = 'keys', label = '› 快捷键一览' },
    { id = 'shortcuts', label = '› 快捷键配置（可自定义 / 恢复默认）' },
    { id = 'guide', label = '› 使用说明' },
    { id = 'config_dir', label = '› 打开配置目录' },
    { id = 'reload', label = '› 重新加载配置' },
    -- 字母快捷键组（顺序固定）：r 重命名 / n 新建 / x 关闭 / d 导航 / i 关于
    { id = 'tab_rename', key = 'r', label = '› 重命名当前标签' },
    { id = 'tab_new', key = 'n', label = '› 新建标签' },
    { id = 'tab_close', key = 'x', label = '› 关闭当前标签' },
    { id = 'tab_nav', key = 'd', label = '› 标签导航（可视化选择）' },
    { id = 'about', key = 'i', label = '› 关于' },
    -- 最下方、且不分配任何序号/字母（key = false）：只能用 ↑↓ + Enter 或鼠标点
    { id = 'exit', key = false, label = '‹ 退出设置中心' },
  }, function(w, p, id)
    if id == 'ssh' then
      UI.ssh(w, p)
    elseif id == 'appearance' then
      UI.appearance(w, p)
    elseif id == 'behavior' then
      UI.behavior(w, p)
    elseif id == 'tab_rename' then
      open_prompt(w, p, '输入新的标签名（留空 + 回车 = 恢复自动标题）', function(w2, p2, line)
        pcall(function() w2:active_tab():set_title(line) end)
        reopen_menu(w2, p2, UI.home, 0)
      end)
    elseif id == 'tab_new' then
      w:perform_action(act.SpawnTab 'CurrentPaneDomain', p)
    elseif id == 'tab_close' then
      w:perform_action(act.CloseCurrentTab { confirm = true }, p)
    elseif id == 'tab_nav' then
      w:perform_action(act.ShowTabNavigator, p)
    elseif id == 'keys' then
      UI.keys(w, p)
    elseif id == 'shortcuts' then
      UI.shortcuts(w, p)
    elseif id == 'guide' then
      UI.guide(w, p)
    elseif id == 'config_dir' then
      w:perform_action(act.SpawnCommandInNewTab { args = { 'explorer.exe', CONFIG_DIR } }, p)
    elseif id == 'reload' then
      w:perform_action(act.ReloadConfiguration, p)
    elseif id == 'about' then
      notify(w, 'WezTerm ' .. wezterm.version .. ' · 配置文件：' .. CONFIG_DIR .. '/wezterm.lua')
    elseif id == 'exit' then
      exit_settings(w, p, UI.home)
    end
  end, nil, settings_exit(UI.home))
end

------------------------------------------------------------
-- 6. 窗格菜单（配合鼠标中键 / Ctrl+Shift+Space）
------------------------------------------------------------
local function pane_menu(window, pane)
  open_menu(window, pane, '窗格操作', {
    { id = 'right', label = '› 向右分屏（左右）' },
    { id = 'left', label = '› 向左分屏（左右）' },
    { id = 'down', label = '› 向下分屏（上下）' },
    { id = 'up', label = '› 向上分屏（上下）' },
    { id = 'top', label = '› 顶格向右分屏（占满标签宽度）' },
    { id = 'swap', label = '› 交换窗格位置（可视化选目标）' },
    { id = 'rotate', label = '› 轮换所有窗格位置' },
    { id = 'move_tab', label = '› 把某个窗格移到新标签' },
    { id = 'zoom', label = '› 当前窗格最大化 / 还原' },
    { id = 'close', label = '› 关闭这个窗格' },
  }, function(w, p, id)
    if id == 'right' then
      w:perform_action(act.SplitPane { direction = 'Right' }, p)
    elseif id == 'left' then
      w:perform_action(act.SplitPane { direction = 'Left' }, p)
    elseif id == 'down' then
      w:perform_action(act.SplitPane { direction = 'Down' }, p)
    elseif id == 'up' then
      w:perform_action(act.SplitPane { direction = 'Up' }, p)
    elseif id == 'top' then
      w:perform_action(act.SplitPane { direction = 'Right', top_level = true }, p)
    elseif id == 'swap' then
      w:perform_action(act.PaneSelect { mode = 'SwapWithActive' }, p)
    elseif id == 'rotate' then
      w:perform_action(act.RotatePanes 'Clockwise', p)
    elseif id == 'move_tab' then
      w:perform_action(act.PaneSelect { mode = 'MoveToNewTab' }, p)
    elseif id == 'zoom' then
      w:perform_action(act.TogglePaneZoomState, p)
    elseif id == 'close' then
      w:perform_action(act.CloseCurrentPane { confirm = true }, p)
    end
  end, '作用于鼠标所在的窗格 · ↑↓ 选择 · Enter / 左键 确认')
end

local function rename_tab(window, pane)
  open_prompt(window, pane, '输入新的标签名（留空 + 回车 = 恢复自动标题）', function(w, p, line)
    pcall(function() w:active_tab():set_title(line) end)
  end)
end

------------------------------------------------------------
-- 7. 应用设置到 config
------------------------------------------------------------
config.font = wezterm.font_with_fallback({
  'DroidSansM Nerd Font Mono',
  'Maple Mono NL NF CN',
  'JetBrains Mono',
  'Noto Color Emoji',
  'Symbols Nerd Font Mono',
}, {
  weight = 'Regular',
  italic = false,
})
config.font_size = settings.font_size
-- 整份 colors（主题原色 + 由主题推导的标签栏/标题栏色）一次给全，
-- 避免只给 colors 而不给主题色时终端本身掉回默认配色。
local boot_colors = themed_colors(settings.color_scheme)
if boot_colors then
  config.colors = boot_colors
else
  config.color_scheme = settings.color_scheme
end
-- 标题条 / 集成按钮跟随主题（colors 里不能写 window_frame）
local boot_frame = themed_window_frame(settings.color_scheme)
if boot_frame then
  config.window_frame = boot_frame
end
config.window_background_opacity = settings.window_background_opacity
config.text_background_opacity = settings.text_background_opacity
config.window_background_image_hsb = {
  brightness = 0.05,
  hue = 1.0,
  saturation = 1.0,
}
if settings.background_image ~= '' and file_exists(settings.background_image) then
  config.window_background_image = settings.background_image
end

config.initial_cols = settings.initial_cols
config.initial_rows = settings.initial_rows

-- 非活动窗格 略微去饱和并变暗
config.inactive_pane_hsb = {
  saturation = 0.8,
  brightness = 0.1,
}

-- 标签栏
-- 标签最小宽度：WezTerm 没有 tab_min_width，撑宽只能靠把标题文本补空格（见 format-tab-title），
-- 而补宽后还要保证 tab_max_width 不小于它，否则又被裁回 16 格。
-- 设为 0（不设置）时这一行完全不写，tab_max_width 保持软件默认值。
if (tonumber(settings.tab_min_width) or 0) > 0 then
  config.tab_max_width = math.max(16, math.floor(settings.tab_min_width))
end
config.use_fancy_tab_bar = true
config.enable_tab_bar = true
config.hide_tab_bar_if_only_one_tab = settings.hide_tab_bar_if_only_one_tab
config.window_close_confirmation = settings.window_close_confirmation

-- 去掉标题栏，按钮并入标签栏
config.window_decorations = 'INTEGRATED_BUTTONS|RESIZE'
config.integrated_title_button_alignment = 'Right'
config.integrated_title_button_color = 'Auto'

-- 渲染
-- 前端决定「窗口怎么把画面交给 Windows 合成」：
--   OpenGL（ANGLE → D3D11，上游默认）：透明一直稳，DWM 合成时会正常带上 alpha
--   WebGpu （DX12 交换链）：性能略好，但部分驱动 + DWM 组合下 alpha 会被拍平，
--                          表现就是「有时透、有时不透」，而且跟下面那层是谁有关
-- 这里默认用 OpenGL；如果你更想要 WebGpu 的帧率，把下面两行的注释对调即可。
config.front_end = 'OpenGL'
-- config.front_end = 'WebGpu'
config.animation_fps = 60
config.max_fps = 60
config.scrollback_lines = 10000
config.audible_bell = 'SystemBeep'
config.visual_bell = {
  fade_in_function = 'EaseIn',
  fade_in_duration_ms = 150,
  fade_out_function = 'EaseOut',
  fade_out_duration_ms = 150,
}

-- ------------------------------------------------------------------
-- Claude Code 这类「备用屏 + 只写变化格子」的 TUI 在 Windows 上会花屏：
-- WezTerm 的终端是 ConPTY 托管的，ConPTY 会把程序连续发出的“定位写”合并，
-- 一旦合并出错，屏幕上就会残留上一帧的碎字；手动拖一下窗口（触发全屏重绘）才恢复。
-- Claude Code 官方为此留了开关：让每帧都整屏重绘，而不是只发差量。
-- 只对 claude 生效（别的程序根本不读这个变量），所以直接放进 pane 的环境里，
-- 省得每次自己 export。详见 https://code.claude.com/docs/en/fullscreen
-- ------------------------------------------------------------------
config.set_environment_variables = {
  CLAUDE_CODE_ALT_SCREEN_FULL_REPAINT = '1',
}

-- 默认 Shell（bash 用 -l 登录模式）
local shell = settings.default_shell
if shell:match('bash$') or shell:match('bash%.exe$') then
  config.default_prog = { shell, '-l' }
else
  config.default_prog = { shell }
end

-- 启动器 / 新建标签菜单：本机 Shell + 已保存的 SSH 主机
config.launch_menu = {
  { label = 'Git Bash', args = { 'C:/Applications/Git/bin/bash.exe', '-l' } },
  { label = 'PowerShell', args = { 'powershell.exe' } },
  { label = 'CMD', args = { 'cmd.exe' } },
}
for _, h in ipairs(load_hosts()) do
  config.launch_menu[#config.launch_menu + 1] = {
    label = 'SSH · ' .. ((h.name ~= '' and h.name) or h.host),
    args = ssh_argv(h),
  }
end

------------------------------------------------------------
-- 8. 快捷键
-- 注意：WezTerm 默认 key_map_preference = Mapped，按键是「按下后实际产生的字符」。
-- 所以 Ctrl+Shift+\ 实际产生的是 "|"，Ctrl+Shift+, 产生的是 "<"，
-- 符号键必须按映射后的字符绑；这里同时挂 phys: 物理位置兜底，避免键盘布局差异。
------------------------------------------------------------
local split_right = act.SplitPane { direction = 'Right' }
local split_down = act.SplitPane { direction = 'Down' }
local open_settings = act_cb(function(w, p) UI.home(w, p) end)

-- 不放进“快捷键配置”页的固定键
local STATIC_KEYS = {
  -- 保留：滚动
  { key = 'k', mods = 'CTRL', action = act.ScrollByLine(-1) },
  { key = 'j', mods = 'CTRL', action = act.ScrollByLine(1) },

  -- 搜索（保留 H 键；另加一个正则搜索）
  { key = 'H', mods = 'CTRL|SHIFT', action = act.Search { CaseInSensitiveString = '' } },
  { key = 'H', mods = 'CTRL|SHIFT|ALT', action = act.Search { Regex = '' } },

  -- 左右分屏的两个兜底写法（主键在快捷键配置页里改）
  { key = '|', mods = 'CTRL|SHIFT', action = split_right },
  { key = 'phys:Backslash', mods = 'CTRL|SHIFT', action = split_right },

  -- 窗格轮换
  { key = 'r', mods = 'CTRL|SHIFT|ALT', action = act.RotatePanes 'Clockwise' },

  -- 设置中心的两个兜底写法（主键在快捷键配置页里改）
  { key = '<', mods = 'CTRL|SHIFT', action = open_settings },
  { key = 'phys:Comma', mods = 'CTRL|SHIFT', action = open_settings },
}

-- 可以在设置里改的那几组：按 BIND_SPECS 里的当前值现拼
local function bound_action(id)
  if id == 'settings' then return open_settings end
  if id == 'split_right' then return split_right end
  if id == 'split_down' then return split_down end
  if id == 'pane_menu' then return act_cb(pane_menu) end
  if id == 'swap_pane' then return act.PaneSelect { mode = 'SwapWithActive' } end
  if id == 'ssh' then return act_cb(function(w, p) UI.ssh(w, p) end) end
  if id == 'rename_tab' then return act_cb(rename_tab) end
  if id == 'reload' then return act.ReloadConfiguration end
end

all_keys = function()
  local out = {}
  for _, e in ipairs(STATIC_KEYS) do out[#out + 1] = e end
  for _, spec in ipairs(BIND_SPECS) do
    local b = parse_bind(bind_string(spec.id))
    local action = bound_action(spec.id)
    if b and action and b.key and b.key ~= '' then
      out[#out + 1] = { key = b.key, mods = b.mods, action = action }
    end
  end
  return out
end

config.keys = all_keys()

------------------------------------------------------------
-- 9. 鼠标
------------------------------------------------------------
config.mouse_bindings = {
  -- 右键粘贴
  {
    event = { Down = { streak = 1, button = 'Right' } },
    mods = 'NONE',
    action = act.PasteFrom 'Clipboard',
  },
  -- 中键单击：窗格菜单（Tabby 风格的右键菜单体验）
  {
    event = { Down = { streak = 1, button = 'Middle' } },
    mods = 'NONE',
    action = act_cb(pane_menu),
  },
  -- Ctrl+Shift + 左键单击任意位置：打开设置中心
  {
    event = { Down = { streak = 1, button = 'Left' } },
    mods = 'CTRL|SHIFT',
    action = act_cb(function(w, p) UI.home(w, p) end),
  },
}

------------------------------------------------------------
-- 10. 状态栏（右侧：中文星期 + 时间 + 单色「设置」按钮外观）
------------------------------------------------------------
local WEEKDAYS = {
  Monday = '周一',
  Tuesday = '周二',
  Wednesday = '周三',
  Thursday = '周四',
  Friday = '周五',
  Saturday = '周六',
  Sunday = '周日',
}

-- 让状态栏时钟每秒刷新
config.status_update_interval = 1000

local function chinese_weekday()
  return WEEKDAYS[os.date('%A')] or '未知'
end

------------------------------------------------------------
-- 11. vim 键菜单（可选，设置在「快捷键配置」里开）
------------------------------------------------------------
-- 内置浮层（InputSelector）的按键全被 WezTerm 的 GUI 层吃掉：Lua 既拿不到光标位置，
-- 也没法往里注入按键，所以 l / gg / G 在那套菜单里不可能实现。
-- 打开「vim 键菜单」后，设置中心的菜单改走这里：按键交给 key table 接管，
-- 列表信息（第几项 / 共几项 / 当前项）显示在状态栏。
local VIM -- { win, pane, title, choices, on_select, on_cancel, idx, pending_g }

local function vim_status_text()
  if not VIM then return nil end
  local c = VIM.choices[VIM.idx]
  local label = c and tostring(c.label or c.id) or ''
  label = label:gsub('^›%s*', '')
  local g = VIM.pending_g and ' g-' or ''
  local q = (VIM.q or '') ~= '' and ('  /' .. VIM.q) or ''
  return string.format(' %s  %d/%d%s%s  ▶ %s ', VIM.title, VIM.idx, #VIM.choices, q, g, label)
end

-- 状态栏右侧只放时间（打开设置时也用它把残留的菜单文字抹掉）
local function paint_clock(w)
  if not w then return end
  local shades = cached_shades(settings.color_scheme)
  local bg = (shades and shades.bar_bg) or '#242a2f'
  local fg = (shades and shades.bar_fg) or '#a19b89'
  pcall(function()
    w:set_right_status(wezterm.format {
      { Foreground = { Color = fg } },
      { Background = { Color = bg } },
      { Text = ' ' .. wezterm.strftime('%Y-%m-%d') .. ' ' .. chinese_weekday() .. ' ' .. wezterm.strftime('%H:%M:%S') .. ' ' },
    })
  end)
end

local function vim_paint()
  if not VIM then return end
  local w = VIM.win
  local shades = cached_shades(settings.color_scheme)
  local bg = (shades and shades.bar_bg) or '#242a2f'
  local fg = (shades and shades.bar_fg) or '#a19b89'
  pcall(function()
    w:set_right_status(wezterm.format {
      { Foreground = { Color = fg } },
      { Background = { Color = bg } },
      { Text = vim_status_text() },
      { Text = ' ' .. wezterm.strftime('%Y-%m-%d') .. ' ' .. chinese_weekday() .. ' ' .. wezterm.strftime('%H:%M:%S') .. ' ' },
    })
  end)
end

------------------------------------------------------------------
-- 在窗口里画出菜单本体（备用屏幕 + 直接注入绘制）
------------------------------------------------------------------
-- 思路：切到终端的「备用屏幕」再画。备用屏是终端自己维护的一层，
-- 退出时一条序列就能把主屏原样还原（连颜色、光标都不动），
-- 所以既能有窗口内多行排版，又不用赌“读屏幕再重绘”那套。
local function hex_rgb(hex)
  local h = tostring(hex or ''):gsub('#', '')
  if #h == 3 then h = h:gsub('(.)', '%1%1') end
  if #h ~= 6 then return 200, 200, 200 end
  return tonumber(h:sub(1, 2), 16) or 200,
    tonumber(h:sub(3, 4), 16) or 200,
    tonumber(h:sub(5, 6), 16) or 200
end

local function fg_seq(hex)
  local r, g, b = hex_rgb(hex)
  return string.format('\27[38;2;%d;%d;%dm', r, g, b)
end

local function bg_seq(hex)
  local r, g, b = hex_rgb(hex)
  return string.format('\27[48;2;%d;%d;%dm', r, g, b)
end

-- 按显示宽度补空格 / 截断
local function cell_pad(text, width)
  text = tostring(text or '')
  if width <= 0 then return '' end
  local used = dw(text)
  if used > width then
    -- 自己按 UTF-8 首字节切字符，别依赖 utf8 库（老版本 Lua 里可能没有）
    local out, acc, i, limit = {}, 0, 1, math.max(1, width - 1)
    while i <= #text do
      local b = text:byte(i)
      local len = 1
      if b >= 0xF0 then len = 4 elseif b >= 0xE0 then len = 3 elseif b >= 0xC0 then len = 2 end
      local ch = text:sub(i, i + len - 1)
      local w = dw(ch)
      if acc + w > limit then break end
      out[#out + 1] = ch
      acc = acc + w
      i = i + len
    end
    text = table.concat(out) .. '…'
    used = acc + dw('…')
  end
  return text .. string.rep(' ', math.max(0, width - used))
end

local function vim_inject(pane, text)
  local ok, res = pcall(function() return pane:inject_output(text) end)
  if not ok then return false end
  if res == false then return false end
  return true
end

-- 把整页画出来，返回一整个字节串（一次注入，不闪）
-- 只取“文字颜色”这一层：底色/透明度全部交给窗口自己的背景（见 vim_screen 里的说明），
-- 所以这里不再准备 bg / sel_bg 这类会被画成不透明色块的颜色
local function menu_palette()
  local s = cached_shades(settings.color_scheme) or {}
  local function str(v) return type(v) == 'string' and v ~= '' end
  return {
    fg = str(s.fg) and s.fg or '#d0d4d8',
    bar_fg = str(s.bar_fg) and s.bar_fg or '#9aa0a6',
    dim = str(s.dim_fg) and s.dim_fg or '#7a8086',
  }
end

------------------------------------------------------------------
-- 搜索：/ 开始输入（实时过滤），Enter 固定，Esc 清空
------------------------------------------------------------------
-- 菜单项大多是中文，键盘打不出汉字，所以给常见项配一列拼音/英文别名：
-- 输入 zt 能搜到「主题」，输入 kjj 能搜到「快捷键」，输入 ssh 也行。
local SEARCH_ALIAS = {
  ssh = 'ssh zhuji zj 主机 连接',
  appearance = 'waiguan wg 外观 主题 字体 透明度 背景',
  behavior = 'xingwei xw 行为 标签栏 关闭确认 shell',
  tabs = 'biaoqian bq 标签页 重命名 新建 关闭 导航',
  tab_rename = 'chongmingming r 重命名 标签 名字',
  tab_new = 'xinjian n 新建 标签',
  tab_close = 'guanbi x 关闭 标签',
  tab_nav = 'daohang d 导航 标签 切换',
  minw = 'kuandu kd zuixiao zx biaoqian bq 宽度 标签 最小 撑宽 minw',
  default = 'moren mr bu shezhi 默认 不设置',
  custom = 'zidingyi zdy 自定义 输入',
  keys = 'kuaijie kjj 快捷键 一览',
  shortcuts = 'kuaijie kjj 快捷键 配置 自定义 恢复 默认',
  guide = 'shuoming sm 说明 帮助 guide help',
  config_dir = 'peizhi pz 配置 目录 文件夹',
  reload = 'chongzai cz 重载 重新加载 reload',
  about = 'guanyu gy 关于 版本',
  -- 退出
  exit = 'tuichu tc 退出 关闭设置',
  -- 外观页
  font = 'ziti zt 字体 字号 大小 font',
  opacity = 'touming tm 透明度 不透明 opacity',
  theme = 'zhuti zt 主题 配色 颜色 theme',
  bg = 'beijing bj 背景 图片 background',
  size = 'chuangkou ck chuangti chiti daxiao chicun 窗口 大小 尺寸 size',
  -- 快捷键配置页
  reset = 'huifu hf 恢复 默认 reset',
  vimmenu = 'vim jianpan jp 键 菜单 按键',
}

-- 中文菜单项没法用键盘直接打出汉字（key table 只收物理按键），所以把每个汉字都配了一份
-- 无声调拼音：搜「zhuti」或「zt」都能命中「主题」，全拼/首字母都算，边打边过滤。
local PY_DATA =
'一:yi 万:wan 三:san 上:shang 下:xia 不:bu 与:yu 专:zhuan 东:dong 丢:diu 两:liang 严:yan '
    .. '个:ge 中:zhong 串:chuan 为:wei 主:zhu 义:yi 之:zhi 也:ye 乱:luan 了:le 事:shi 二:er '
    .. '于:yu 五:wu 些:xie 交:jiao 产:chan 仍:reng 从:cong 他:ta 代:dai 以:yi 们:men 件:jian '
    .. '任:ren 份:fen 优:you 会:hui 伤:shang 但:dan 位:wei 住:zhu 体:ti 何:he 余:yu 作:zuo '
    .. '使:shi 例:li 依:yi 侧:ce 便:bian 保:bao 信:xin 修:xiu 借:jie 值:zhi 做:zuo 停:ting '
    .. '像:xiang 元:yuan 先:xian 光:guang 免:mian 兜:dou 入:ru 全:quan 六:liu 共:gong 关:guan 其:qi '
    .. '具:ju 兼:jian 内:nei 再:zai 写:xie 准:zhun 几:ji 出:chu 击:ji 函:han 分:fen 切:qie '
    .. '列:lie 则:ze 删:shan 判:pan 别:bie 到:dao 制:zhi 刷:shua 刻:ke 前:qian 剩:sheng 副:fu '
    .. '加:jia 动:dong 助:zhu 包:bao 化:hua 匹:pi 区:qu 千:qian 半:ban 单:dan 占:zhan 卡:ka '
    .. '即:ji 原:yuan 去:qu 参:can 又:you 反:fan 发:fa 取:qu 受:shou 变:bian 叠:die 口:kou '
    .. '另:ling 只:zhi 可:ke 台:tai 右:you 号:hao 吃:chi 各:ge 合:he 同:tong 名:ming 后:hou '
    .. '向:xiang 否:fou 含:han 启:qi 周:zhou 命:ming 和:he 响:xiang 哪:na 器:qi 四:si 回:hui '
    .. '因:yin 固:gu 图:tu 在:zai 地:di 址:zhi 坏:huai 块:kuai 基:ji 堆:dui 增:zeng 声:sheng '
    .. '备:bei 复:fu 外:wai 多:duo 大:da 太:tai 失:shi 头:tou 夹:jia 套:tao 如:ru 始:shi '
    .. '婪:lan 子:zi 字:zi 存:cun 它:ta 完:wan 定:ding 实:shi 客:ke 容:rong 宽:kuan 密:mi '
    .. '对:dui 导:dao 射:she 小:xiao 少:shao 就:jiu 尾:wei 局:ju 层:ceng 屏:ping 属:shu 工:gong '
    .. '左:zuo 差:cha 己:ji 已:yi 布:bu 带:dai 帧:zhen 帮:bang 常:chang 幕:mu 并:bing 序:xu '
    .. '库:ku 应:ying 底:di 度:du 延:yan 建:jian 开:kai 异:yi 弃:qi 式:shi 张:zhang 强:qiang '
    .. '当:dang 录:lu 形:xing 往:wang 径:jing 得:de 微:wei 心:xin 必:bi 快:kuai 忽:hu 态:tai '
    .. '思:si 性:xing 恢:hui 息:xi 悬:xuan 想:xiang 意:yi 成:cheng 或:huo 截:jie 户:hu 所:suo '
    .. '手:shou 才:cai 打:da 执:zhi 找:zhao 把:ba 抢:qiang 护:hu 抹:mo 拉:la 拖:tuo 择:ze '
    .. '拼:pin 拽:zhuai 拿:na 持:chi 挂:gua 按:an 损:sun 换:huan 据:ju 捷:jie 掉:diao 排:pai '
    .. '接:jie 推:tui 提:ti 搜:sou 摘:zhai 撑:cheng 撞:zhuang 操:cao 擦:ca 支:zhi 收:shou 改:gai '
    .. '放:fang 效:xiao 数:shu 敲:qiao 整:zheng 文:wen 断:duan 新:xin 方:fang 无:wu 既:ji 日:ri '
    .. '旧:jiu 时:shi 明:ming 星:xing 映:ying 是:shi 显:xian 普:pu 景:jing 暗:an 更:geng 替:ti '
    .. '最:zui 有:you 期:qi 未:wei 末:mo 本:ben 机:ji 条:tiao 来:lai 板:ban 构:gou 果:guo '
    .. '某:mou 染:ran 柔:rou 标:biao 栏:lan 样:yang 格:ge 框:kuang 案:an 档:dang 模:mo 次:ci '
    .. '止:zhi 正:zheng 步:bu 死:si 残:can 段:duan 母:mu 每:mei 比:bi 永:yong 汉:han 污:wu '
    .. '没:mei 法:fa 注:zhu 活:huo 浅:qian 浮:fu 消:xiao 深:shen 清:qing 渲:xuan 滚:gun 满:man '
    .. '滤:lv 漏:lou 灰:hui 点:dian 烁:shuo 焦:jiao 然:ran 照:zhao 爆:bao 片:pian 版:ban 物:wu '
    .. '状:zhuang 现:xian 理:li 生:sheng 用:yong 由:you 画:hua 界:jie 留:liu 略:lve 登:deng 白:bai '
    .. '的:de 盘:pan 目:mu 直:zhi 相:xiang 看:kan 真:zhen 眼:yan 着:zhe 知:zhi 短:duan 码:ma '
    .. '础:chu 确:que 磁:ci 示:shi 离:li 私:si 种:zhong 秒:miao 称:cheng 移:yi 程:cheng 空:kong '
    .. '窗:chuang 立:li 端:duan 符:fu 第:di 等:deng 签:qian 算:suan 管:guan 箭:jian 粘:zhan 粥:zhou '
    .. '糊:hu 系:xi 素:su 索:suo 紧:jin 级:ji 纯:chun 线:xian 组:zu 终:zhong 经:jing 绑:bang '
    .. '绘:hui 给:gei 统:tong 继:ji 续:xu 维:wei 缀:zhui 缓:huan 编:bian 缩:suo 置:zhi 老:lao '
    .. '而:er 背:bei 能:neng 脚:jiao 自:zi 至:zhi 致:zhi 航:hang 色:se 节:jie 若:ruo 英:ying '
    .. '菜:cai 落:luo 藏:cang 行:xing 补:bu 表:biao 被:bei 装:zhuang 西:xi 要:yao 见:jian 观:guan '
    .. '视:shi 览:lan 觉:jue 角:jiao 触:chu 认:ren 让:rang 记:ji 设:she 证:zheng 识:shi 词:ci '
    .. '该:gai 语:yu 误:wu 说:shuo 请:qing 读:du 调:diao 败:bai 贪:tan 贴:tie 赌:du 赖:lai '
    .. '走:zou 起:qi 跑:pao 跟:gen 路:lu 跳:tiao 身:shen 车:che 轮:lun 载:zai 较:jiao 辑:ji '
    .. '输:shu 边:bian 达:da 过:guo 运:yun 返:fan 还:hai 这:zhe 进:jin 远:yuan 连:lian 追:zhui '
    .. '退:tui 选:xuan 透:tou 逐:zhu 通:tong 速:su 造:zao 逻:luo 避:bi 那:na 部:bu 都:dou '
    .. '配:pei 里:li 重:zhong 钟:zhong 钥:yao 钮:niu 铺:pu 锅:guo 错:cuo 键:jian 长:zhang 闪:shan '
    .. '闭:bi 问:wen 间:jian 阻:zu 际:ji 除:chu 随:sui 隐:yin 隔:ge 集:ji 需:xu 非:fei '
    .. '靠:kao 面:mian 音:yin 页:ye 顶:ding 项:xiang 顺:shun 须:xu 预:yu 题:ti 颜:yan 风:feng '
    .. '饰:shi 饱:bao 馈:kui 首:shou 验:yan 黑:hei 默:mo 鼠:shu 齐:qi '

local PY_CHAR -- 懒加载：字 -> 拼音
local PY_CACHE = {} -- 懒加载：item id -> { full = 全拼, ini = 首字母 }

local function py_map()
  if not PY_CHAR then
    PY_CHAR = {}
    for ch, s in PY_DATA:gmatch('([^%s:]+):([^%s]+)') do PY_CHAR[ch] = s end
  end
  return PY_CHAR
end

-- 按 UTF-8 字符切（不依赖 utf8 库，老版本 WezTerm 里没有）
local function py_of(text)
  local map = py_map()
  local full, ini = {}, {}
  local i = 1
  while i <= #text do
    local b = text:byte(i)
    local len = 1
    if b >= 0xF0 then len = 4 elseif b >= 0xE0 then len = 3 elseif b >= 0xC0 then len = 2 end
    local ch = text:sub(i, i + len - 1)
    local py = map[ch]
    if py then
      full[#full + 1] = py
      ini[#ini + 1] = py:sub(1, 1)
    elseif len == 1 and ch:match('^[A-Za-z0-9]$') then
      local lc = ch:lower()
      full[#full + 1] = lc
      ini[#ini + 1] = lc
    end
    i = i + len
  end
  return table.concat(full), table.concat(ini)
end

local function py_match(c, id, letters)
  local key = id ~= '' and id or tostring(c and c.label or '')
  local cache = PY_CACHE[key]
  if not cache then
    -- 只用菜单名算拼音；别名（wg / kjj 这类）已经在 hay 里按原文匹配过了，
    -- 混进来会拼出假串（比如 cz + zhongzai 里冒出 zz），反而误命中。
    local full, ini = py_of(tostring(c and c.label or ''))
    cache = { full = full, ini = ini }
    PY_CACHE[key] = cache
  end
  if cache.full:find(letters, 1, true) then return true end
  return cache.ini:find(letters, 1, true) ~= nil
end

local function vim_match(c, q)
  if q == '' then return true end
  local label = tostring(c and (c.label or c.id) or '')
  local id = tostring(c and c.id or '')
  local alias = tostring(SEARCH_ALIAS[id] or '')
  local hay = (label .. ' ' .. id .. ' ' .. alias):lower()
  if hay:find(q, 1, true) then return true end
  local squashed = hay:gsub('%s+', '')
  local needle = q:gsub('%s+', '')
  if needle ~= '' and squashed:find(needle, 1, true) then return true end
  -- 只留字母数字，拿去比拼音（全拼 + 首字母）：打 zt / zhuti 都命中「主题」
  local letters = needle:gsub('[^%w]', '')
  if letters == '' then return false end
  return py_match(c, id, letters)
end

-- 当前过滤条件下真正能看到的那些行的真实下标（顺序永远是原顺序，只做“隐藏”）
local function vim_visible(m)
  local out = {}
  if not m then return out end
  local q = tostring(m.q or ''):lower()
  for i, c in ipairs(m.choices) do
    if vim_match(c, q) then out[#out + 1] = i end
  end
  return out
end

local function vim_screen(m)
  local pane = m.pane
  local cols, rows = 100, 30
  pcall(function()
    local d = pane:get_dimensions()
    if type(d) == 'table' and tonumber(d.cols) and tonumber(d.rows) then
      cols, rows = tonumber(d.cols), tonumber(d.rows)
    end
  end)
  local t = menu_palette()
  local n = #m.choices

  local function raw_label(c)
    return tostring(c and (c.label or c.id) or '')
  end
  -- 注意：Lua 的模式是按字节走的，'[›‹]' 这种字符集会退化成字节集合把中文箭头截断，
  -- 所以这里按字节前缀逐个比对。
  local ARROW_IN, ARROW_OUT = '›', '‹'
  local function strip_arrows(s)
    s = s:gsub('^%s+', '')
    local head = s:sub(1, #ARROW_IN)
    if head == ARROW_IN or head == ARROW_OUT then
      s = s:sub(#ARROW_IN + 1):gsub('^%s+', '')
    end
    return s
  end
  local function label_of(c)
    return strip_arrows(raw_label(c))
  end
  local function is_group(c)
    return label_of(c):match('^──') ~= nil
  end
  -- 原来的 label 用 › 开头表示“点进去还有下一级”，这里改成行尾右对齐的小箭头
  local function enterable(c)
    return raw_label(c):match('^%s*›') ~= nil
  end

  -- 可见列表：搜索时只把不匹配的行藏起来，顺序仍是原顺序
  local vlist = vim_visible(m)
  local n = #vlist
  -- 当前光标在可见列表里的位置
  local pos = 0
  for i, real in ipairs(vlist) do
    if real == m.idx then pos = i break end
  end
  if pos == 0 then pos = (n > 0 and 1 or 0) end

  -- 内容宽度以“最宽的那一项”为准，不再整窗拉满；位置仍然贴窗口左上角
  local maxw = 26
  for _, c in ipairs(m.choices) do
    local w = 1 + 2 + 1 + 1 + 1 + dw(label_of(c)) -- 空格 + 序号 + 空格 + ▶ + 空格 + 文字
    if w > maxw then maxw = w end
  end
  local panel_w = math.min(maxw + 4, math.max(24, cols))
  local left = 1
  local top = 1
  -- 搜索时最底下一行留给“输入框”（就在这一页里，不在别处），列表相应少一行
  local searching = m.typing or (m.q or '') ~= ''
  local list_bottom = rows - (searching and 1 or 0)
  local vis = math.max(1, list_bottom - top)

  local first = 1
  if n > vis then
    first = pos - math.floor(vis / 2)
    if first < 1 then first = 1 end
    if first + vis - 1 > n then first = n - vis + 1 end
  end

  -- 清屏用「默认底色」：这样备用屏透出的是 WezTerm 窗口自己的背景
  -- （主题底色 + window_background_opacity 透明度 + 背景图），跟配置窗口完全一致。
  -- 不再自己刷一层主题色，否则页面会比窗口“更实”，看着像两块不同的东西。
  local buf = { '\27[?25l', '\27[H', '\27[0m\27[2J' }
  -- put(行, 列, 文字, 前景/属性, 底色)
  local function put(r, c, text, style, bg)
    buf[#buf + 1] = string.format('\27[%d;%dH', r, c)
    if bg then buf[#buf + 1] = bg_seq(bg) end
    if style then buf[#buf + 1] = style end
    buf[#buf + 1] = text
    buf[#buf + 1] = '\27[0m'
  end

  -- 顶栏（铺满窗口宽）：左边标题 + 页码 + 滚动提示，右边靠右对齐按键提示
  -- 搜索词不放这里了，它有自己的输入行（页面最底部那一行）
  local page = string.format(' %d/%d', pos, n)
  local more = ''
  if n > vis then
    more = (first > 1 and (' ↑' .. (first - 1)) or '') .. (first + vis <= n and (' ↓' .. (n - (first + vis) + 1)) or '')
  end
  local head_left = '  ' .. tostring(m.title or '') .. page .. more
  local room = cols - dw(head_left) - 1
  local candidates
  if m.typing then
    candidates = {
      ' 输入即过滤（中文打拼音，如 zhuti / zt）   Enter 固定   Esc 清空 ',
      ' 输入即过滤（中文打拼音）   Enter 固定   Esc 清空 ',
      ' Enter 固定   Esc 清空 ',
      ' Esc 清空 ',
    }
  elseif (m.q or '') ~= '' then
    candidates = {
      ' 搜索已固定   Esc 清空   j/k 移动   l 进入   h 返回 ',
      ' Esc 清空   j/k 移动   l 进入 ',
      ' Esc 清空 ',
    }
  else
    candidates = {
      ' j/k 移动   字母/1-9 直达   l 进入   h 返回   gg/G 首尾   / 搜索   q 退出 ',
      ' j/k 移动   字母 直达   l 进入   h 返回   / 搜索   q 退出 ',
      ' j/k   字母   l   h   / 搜索   q ',
      ' j/k   l   h   /   q ',
    }
  end
  local hint = ''
  for _, h in ipairs(candidates) do
    if dw(h) <= room then hint = h; break end
  end
  put(top, left, fg_seq(t.fg) .. '\27[1m' .. cell_pad(head_left, cols - dw(hint)), nil, nil)
  if hint ~= '' then
    put(top, cols - dw(hint) + 1, fg_seq(t.bar_fg) .. '\27[2m' .. hint, nil, nil)
  end

  -- 列表：序号列固定宽度，▶ 单占一格，所以所有文字严格对齐
  for i = 0, vis - 1 do
    local vpos = first + i
    local idx = vlist[vpos]
    local c = idx and m.choices[idx]
    if not c then break end
    if is_group(c) then
      put(top + 1 + i, left, fg_seq(t.dim) .. '\27[2m' .. cell_pad('  ' .. label_of(c), panel_w), nil, nil)
    else
      -- 序号列：菜单项自己指定了字母（n/r/x/d/i 这类）就显示字母并支持直选，
      -- 其余的显示“可见位置”数字，跟 1-9 的语义一致
      local seq = (type(c.key) == 'string' and #c.key == 1) and c.key or (vpos <= 9 and tostring(vpos) or '')
      local selected = (idx == m.idx)
      local body = string.format(' %2s %s %s', seq, selected and '▶' or ' ', label_of(c))
      -- 行尾固定两格：一个 › 表示还能进入，再一个空格收边；宽度按实际字符宽度算，避免错位
      local tail = (enterable(c) and '›' or ' ') .. ' '
      local line = cell_pad(body, panel_w - dw(tail)) .. tail
      -- 选中行用「反显」：底色仍透出窗口背景，看上去就像终端自己的选区，
      -- 不再是贴一块不透明的色块
      if selected then
        put(top + 1 + i, left, '\27[7m\27[1m' .. line, nil, nil)
      else
        put(top + 1 + i, left, fg_seq(t.fg) .. line, nil, nil)
      end
    end
  end

  -- 搜不到东西时给一行提示，别让整页空着像坏了
  local drawn = math.max(0, math.min(n - first + 1, vis))
  if n == 0 then
    drawn = 1
    put(top + 1, left, fg_seq(t.dim) .. '\27[2m' .. cell_pad('  （没有匹配项：中文请打拼音，如 zhuti / zt；Esc 清空）', panel_w), nil, nil)
  end

  -- 列表没铺满的那几行也写一遍空格：万一终端不支持“带背景色擦除”，这里兜住，
  -- 空格用的是默认底色，透出来的还是窗口背景
  local blank = string.rep(' ', math.max(panel_w, cols))
  for r = top + 1 + drawn, list_bottom do
    put(r, 1, blank, nil, nil)
  end

  -- 最底下一行的搜索输入框：就在这一页里面，不弹任何浮层、不换页
  if searching then
    local q = tostring(m.q or '')
    local field, bar_hint
    if m.typing then
      field = '  搜索  ' .. q .. '_'
      bar_hint = ' 中文打拼音 zhuti / zt   Enter 固定   Esc 清空 '
      if dw(bar_hint) > cols - dw(field) - 1 then bar_hint = ' 中文打拼音   Enter 固定   Esc 清空 ' end
      if dw(bar_hint) > cols - dw(field) - 1 then bar_hint = ' Enter 固定   Esc 清空 ' end
    else
      field = '  搜索  ' .. q
      bar_hint = ' 已固定   Esc 清空   j/k 移动   l 进入 '
      if dw(bar_hint) > cols - dw(field) - 1 then bar_hint = ' Esc 清空 ' end
    end
    if dw(bar_hint) > cols - dw(field) - 1 then bar_hint = '' end
    local field_line = cell_pad(field, cols - dw(bar_hint))
    put(rows, 1, field_line, fg_seq(t.fg) .. '\27[1m', nil)
    if bar_hint ~= '' then
      put(rows, cols - dw(bar_hint) + 1, fg_seq(t.bar_fg) .. '\27[2m' .. bar_hint, nil, nil)
    end
  end

  buf[#buf + 1] = '\27[?25h'
  return table.concat(buf)
end

-- 统一入口：能画就画整屏（窗口内多行），不能画就退回标题栏那一行
local function vim_draw()
  local m = VIM
  if not m then return end
  if m.alt == nil then
    m.alt = vim_inject(m.pane, '\27[?1049h')
  end
  if m.alt then
    if vim_inject(m.pane, vim_screen(m)) then
      -- 进备用屏的第一帧把顶栏清成时间（只清一次，别每次按键都刷）
      if not m.clock_cleared then
        m.clock_cleared = true
        paint_clock(m.win)
      end
      return
    end
    -- 注入失败：把备用屏退掉，改用状态栏
    m.alt = false
    pcall(function() m.pane:inject_output('\27[?1049l') end)
  end
  vim_paint()
end

-- 离开 vim 菜单：先摘掉 key table（否则会连输入框的按键一起吃掉），
-- 再退出备用屏（原屏幕内容由终端自己还原，一点都不损），最后收回状态栏
local function vim_leave(window, pane)
  local m = VIM
  VIM = nil
  local w = window or (m and m.win)
  local p = pane or (m and m.pane)
  if m and m.alt and p then
    pcall(function() p:inject_output('\27[?1049l') end)
  end
  if w then
    pcall(function() w:perform_action(act.PopKeyTable, p) end)
    paint_clock(w)
  end
  return m
end

local function vim_select(i)
  local m = VIM
  if not m then return end
  local c = m.choices[i]
  if not c then return end
  m.idx = i
  vim_leave(m.win, m.pane)
  m.on_select(m.win, m.pane, c.id or c.label, c.label)
end

-- 当前光标在可见列表里的位置（0 = 不在可见列表里）
local function vim_pos_of(vl)
  if not VIM then return 0 end
  for i, real in ipairs(vl) do
    if real == VIM.idx then return i end
  end
  return 0
end

local function vim_move(delta)
  return act_cb(function()
    if not VIM then return end
    VIM.pending_g = false
    local vl = vim_visible(VIM)
    local n = #vl
    if n == 0 then return vim_draw() end
    local pos = vim_pos_of(vl)
    if pos == 0 then pos = 1 else pos = ((pos - 1 + delta) % n) + 1 end
    VIM.idx = vl[pos]
    vim_draw()
  end)
end

local function vim_jump(i)
  return act_cb(function()
    if not VIM then return end
    VIM.pending_g = false
    local vl = vim_visible(VIM)
    if i >= 1 and i <= #vl then VIM.idx = vl[i] end
    vim_draw()
  end)
end

local function vim_top()
  if not VIM then return end
  VIM.pending_g = false
  local vl = vim_visible(VIM)
  if #vl > 0 then VIM.idx = vl[1] end
  vim_draw()
end

-- g 按一次记下“g-”，再按一次 = gg 跳首行（与 vim 一致）
local function vim_g()
  if not VIM then return end
  if VIM.pending_g then
    VIM.pending_g = false
    local vl = vim_visible(VIM)
    if #vl > 0 then VIM.idx = vl[1] end
  else
    VIM.pending_g = true
  end
  vim_draw()
end

local function vim_tail()
  if not VIM then return end
  VIM.pending_g = false
  local vl = vim_visible(VIM)
  if #vl > 0 then VIM.idx = vl[#vl] end
  vim_draw()
end

local function vim_exec()
  if not VIM then return end
  vim_select(VIM.idx)
end

------------------------------------------------------------------
-- 搜索的按键行为
------------------------------------------------------------------
local vim_quit -- 前置声明（Esc 清空 / 退出两用，实现在下面）

local function vim_type_ch(ch)
  local m = VIM
  if not m or not m.typing then return end
  if #(m.q or '') >= 24 then return end -- 别让关键词长到把顶栏撑爆
  m.q = (m.q or '') .. ch
  local vl = vim_visible(m)
  if #vl > 0 and vim_pos_of(vl) == 0 then m.idx = vl[1] end
  vim_draw()
end

-- 退格：删掉关键词最后一个字符（按 UTF-8 边界删，别切坏多字节）
local function vim_backspace()
  local m = VIM
  if not m or not m.typing then return end
  local q = m.q or ''
  if q == '' then return end
  local cut = #q
  while cut > 1 do
    local b = q:byte(cut)
    if b < 0x80 or b >= 0xC0 then break end
    cut = cut - 1
  end
  m.q = q:sub(1, cut - 1)
  local vl = vim_visible(m)
  if #vl > 0 and vim_pos_of(vl) == 0 then m.idx = vl[1] end
  vim_draw()
end

-- 「/」：原地进入搜索——页面不重开、不清屏，只是最底下一行变成输入框（新开一个空关键词）
local function vim_begin_search()
  local m = VIM
  if not m then return end
  if m.typing then return end -- 已经在输入了，别把已打的字冲掉
  m.typing = true
  m.lock = false
  m.pending_g = false
  m.q = ''
  vim_draw()
end

-- 回车：输入中 → 固定搜索（停在列表里，不退出）；已固定 → 执行当前项
local function vim_enter()
  local m = VIM
  if not m then return end
  if m.typing then
    m.typing = false
    m.lock = (m.q or '') ~= ''
    return vim_draw()
  end
  vim_exec()
end

-- Esc：有搜索词就先清空（不退出菜单），没有才退出
local function vim_escape()
  local m = VIM
  if not m then return end
  if m.typing or (m.q or '') ~= '' then
    m.q = ''
    m.typing = false
    m.lock = false
    return vim_draw()
  end
  vim_quit()
end

-- 搜索输入状态下，哪些键应该变成“输入字符”
-- 注意：act_cb 就是 wezterm.action_callback，真机返回的是 Callback action，
-- 里面拿不到原来的 Lua 闭包（没有 __cb 这种字段），所以这里做兼容：
--   · 函数        → 直接调用
--   · {__cb=fn}   → 离线 mock 的形状，取 fn
--   · 其它 action → 原样交给 perform_action
local function act_unwrap(action)
  if type(action) == 'function' then return action end
  if type(action) == 'table' and type(action.__cb) == 'function' then return action.__cb end
  if action ~= nil then
    return function(w, p)
      if w and w.perform_action then w:perform_action(action, p) end
    end
  end
  return function() end
end

local function vim_bind(ch, action)
  local inner = act_unwrap(action)
  return act_cb(function(w, p)
    local m = VIM
    if m and m.typing and ch then return vim_type_ch(ch) end
    return inner(w, p)
  end)
end

local function vim_char(ch, start_ok)
  return act_cb(function()
    local m = VIM
    if not m then return end
    if m.typing then return vim_type_ch(ch) end
    -- 页面里显式给了字母快捷键的项（n 新建 / r 重命名 / x 关闭 / d 导航 / i 关于）：
    -- 没在搜索输入状态时，字母优先当快捷键直接执行；其余字母才就地开始过滤
    if start_ok then
      for i, c in ipairs(m.choices) do
        if c.key == ch then
          m.pending_g = false
          return vim_select(i)
        end
      end
    end
    -- 没在输入状态时直接敲字母：就地开始实时过滤（已固定的关键词就接着往后加）
    if start_ok then
      m.typing = true
      m.lock = false
      m.pending_g = false
      vim_type_ch(ch)
    end
  end)
end

-- Esc / q：等于浮层里的“空选择”（设置中心的误触保护那套逻辑照旧生效）
vim_quit = function()
  local m = VIM
  if not m then return end
  vim_leave(m.win, m.pane)
  if m.on_cancel then m.on_cancel(m.win, m.pane) end
end

-- h：走到本页的「返回」那一行，效果和用鼠标点它完全一样
local function vim_back()
  if not VIM then return end
  for i, c in ipairs(VIM.choices) do
    local id = tostring(c.id or '')
    if id == 'back' or id:match('^back_to') then return vim_select(i) end
  end
  vim_quit()
end

vim_open = function(window, pane, title, choices, on_select, description, on_cancel)
  -- 已经在菜单里就先把旧 table 摘掉，避免 ActivateKeyTable 层层堆叠
  local was_alt = VIM and VIM.alt
  if VIM then pcall(function() window:perform_action(act.PopKeyTable, pane) end) end
  VIM = {
    win = window,
    pane = pane,
    title = title,
    choices = choices,
    on_select = on_select,
    on_cancel = on_cancel,
    idx = 1,
    pending_g = false,
    -- 搜索状态：q 关键词，typing 正在输入，lock 回车后固定
    q = '',
    typing = false,
    lock = false,
    -- 上一页已经在备用屏里就继续复用，别再切一层
    alt = was_alt,
  }
  vim_draw()
  local ok = pcall(function()
    window:perform_action(act.ActivateKeyTable {
      name = 'vim_menu',
      one_shot = false,
      -- false = 未知按键也被这张表吃掉（不会漏进 shell 里变成乱码），退出只认 Esc / q / h
      until_unknown = false,
    }, pane)
  end)
  if not ok then
    -- 万一这版不支持 key table，别把用户卡在没有反馈的菜单里，退回内置浮层
    local was_alt = VIM and VIM.alt
    VIM = nil
    if was_alt then pcall(function() pane:inject_output('\27[?1049l') end) end
    return false
  end
  return true
end

-- 输入状态下要能被当成字符的键（其余按键在输入状态下不响应）
local SEARCH_KEYS = 'abcdefghijklmnopqrstuvwxyz0123456789-_.'
local VIM_NAV_KEYS = 'jkghlq'

local vim_menu_keys = {
  { key = 'j', action = vim_bind('j', vim_move(1)) },
  { key = 'k', action = vim_bind('k', vim_move(-1)) },
  { key = 'DownArrow', action = vim_move(1) },
  { key = 'UpArrow', action = vim_move(-1) },
  { key = 'g', action = vim_bind('g', act_cb(vim_g)) },    -- gg = 跳到顶部
  { key = 'G', action = vim_bind('g', act_cb(vim_tail)) }, -- G  = 跳到底部
  { key = 'l', action = vim_bind('l', act_cb(vim_exec)) },  -- l  = 进入下一级 / 执行
  { key = 'RightArrow', action = act_cb(vim_exec) },
  { key = 'Enter', action = act_cb(vim_enter) },
  { key = 'h', action = vim_bind('h', act_cb(vim_back)) }, -- h  = 上一级
  { key = 'LeftArrow', action = act_cb(vim_back) },
  { key = 'Escape', action = act_cb(vim_escape) },
  { key = 'q', action = vim_bind('q', act_cb(vim_quit)) },
  -- / 就在这一页里开始搜索（不弹任何浮层、不换页）
  { key = '/', action = act_cb(vim_begin_search) },
  { key = '/', mods = 'SHIFT', action = act_cb(vim_begin_search) },
  -- 空格当普通字符用（「SSH 管理」这种带空格的名字才搜得到）
  { key = 'Space', action = vim_char(' ', false) },
  { key = 'Backspace', action = act_cb(vim_backspace) },
  { key = 'Delete', action = act_cb(vim_backspace) },
}

for _, spec in ipairs({ { '1', 1 }, { '2', 2 }, { '3', 3 }, { '4', 4 }, { '5', 5 }, { '6', 6 }, { '7', 7 }, { '8', 8 }, { '9', 9 } }) do
  local ch, n = spec[1], spec[2]
  vim_menu_keys[#vim_menu_keys + 1] = { key = ch, action = vim_bind(ch, vim_jump(n)) }
end

-- 剩下的字母/符号：输入状态下追加字符；没在输入状态时敲字母/数字会就地开始实时过滤
local SYMBOL_KEYS = '-_.'
for i = 1, #SEARCH_KEYS do
  local ch = SEARCH_KEYS:sub(i, i)
  if not VIM_NAV_KEYS:find(ch, 1, true) then
    local start_ok = SYMBOL_KEYS:find(ch, 1, true) == nil
    vim_menu_keys[#vim_menu_keys + 1] = { key = ch, action = vim_char(ch, start_ok) }
  end
end

-- 菜单里也能重载配置（否则会被 key table 吃掉）
vim_menu_keys[#vim_menu_keys + 1] = {
  key = 'l',
  mods = 'CTRL|SHIFT|ALT',
  action = act_cb(function(w, p)
    vim_leave(w, p)
    w:perform_action(act.ReloadConfiguration, p)
  end),
}

config.key_tables = { vim_menu = vim_menu_keys }

-- 状态栏右侧：只显示中文星期 + 日期时间（不放任何按钮/提示文字）
-- 设置中心入口：标签栏 + 按钮右键/中键、Ctrl+Shift+单击、Ctrl+,
wezterm.on('update-status', function(window, pane)
  -- 底色跟随主题：和标题栏 / 标签栏用同一个 bar 色，整条顶栏是一体的
  local shades = cached_shades(settings.color_scheme)
  local bar_bg = (shades and shades.bar_bg) or '#242a2f'
  local bar_fg = (shades and shades.bar_fg) or '#a19b89'
  local items = {
    { Foreground = { Color = bar_fg } },
    { Background = { Color = bar_bg } },
  }
  -- 只有「备用屏画不出来、退回标题栏一行」时，才把菜单放进状态栏；
  -- 正常在窗口里整页显示时，标题栏只留时间，不显示任何设置内容
  local menu = (VIM and VIM.alt == false) and vim_status_text() or nil
  if menu then
    items[#items + 1] = { Text = menu }
  end
  items[#items + 1] = {
    Text = ' ' .. wezterm.strftime('%Y-%m-%d') .. ' ' .. chinese_weekday() .. ' ' .. wezterm.strftime('%H:%M:%S') .. ' ',
  }
  window:set_right_status(wezterm.format(items))
end)

-- 标签栏「+」按钮：左键保持默认（新建标签），右键 / 中键打开设置中心
wezterm.on('new-tab-button-click', function(window, pane, button, default_action)
  if button == 'Left' then
    return -- 交回默认行为
  end
  UI.home(window, pane)
  return false -- 阻止默认行为
end)

return config















