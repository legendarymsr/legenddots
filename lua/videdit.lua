-- videdit.lua — plain-text video timelines (.ved) → mpv preview / ffmpeg render
-- line: <path> [start-end] [speed=1.5] [mute] [vol=0.5] [text="caption"]
local M = {}

local function ts(s) -- "5", "1:05.5", "00:01:05" → seconds
  if not s or s == "" then return nil end
  local n = 0
  for p in s:gmatch("[^:]+") do n = n * 60 + tonumber(p) end
  return n
end

local function tokens(s)
  local t, i = {}, 1
  while true do
    i = select(2, s:find("^%s*", i)) + 1
    if i > #s then return t end
    local tok = s:match('^[^%s"]*"[^"]*"', i) or s:match("^%S+", i)
    t[#t + 1], i = tok:gsub('"', ""), i + #tok
  end
end

function M.parse(line, dir)
  if line:match("^%s*$") or line:match("^%s*#") then return nil end
  local tk = tokens(line)
  local c = { path = table.remove(tk, 1), speed = 1, vol = 1 }
  if not c.path:match("^/") then c.path = (dir or vim.fn.getcwd()) .. "/" .. c.path end
  for _, t in ipairs(tk) do
    local a, b = t:match("^([%d:.]*)%-([%d:.]*)$")
    local k, v = t:match("^(%w+)=(.*)$")
    if a then c.ss, c.to = ts(a), ts(b)
    elseif t == "mute" then c.mute = true
    elseif k == "speed" or k == "vol" then c[k] = tonumber(v)
    elseif k == "text" then c.text = v end
  end
  return c
end

local function dir() local f = vim.fn.expand("%:p:h"); return f ~= "" and f or nil end
local function clips()
  local r = {}
  for _, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do r[#r + 1] = M.parse(l, dir()) end
  return r
end
local function cur() return M.parse(vim.api.nvim_get_current_line(), dir()) end

local function probe(path)
  local out = vim.fn.system({ "ffprobe", "-v", "error", "-show_entries",
    "stream=codec_type,codec_name,width,height,r_frame_rate:format=duration", "-of", "json", path })
  return vim.v.shell_error == 0 and vim.json.decode(out) or nil
end
local function has_audio(p)
  for _, s in ipairs((probe(p) or {}).streams or {}) do if s.codec_type == "audio" then return true end end
end
local function len(c) -- trimmed source length in seconds
  return (c.to or tonumber((probe(c.path) or { format = {} }).format.duration) or 0) - (c.ss or 0)
end

local function mpv(args)
  if vim.env.DISPLAY or vim.env.WAYLAND_DISPLAY then return vim.fn.jobstart(args, { detach = true }) end
  vim.cmd("tabnew"); table.insert(args, 2, "--vo=tct"); vim.fn.termopen(args); vim.cmd("startinsert")
end

function M.mpv_args(c)
  local a = { "mpv", "--speed=" .. c.speed, "--volume=" .. c.vol * 100 }
  if c.ss then a[#a + 1] = "--start=" .. c.ss end
  if c.to then a[#a + 1] = "--end=" .. c.to end
  if c.mute then a[#a + 1] = "--mute=yes" end
  a[#a + 1] = c.path
  return a
end
function M.edl(cs)
  local p = {}
  for _, c in ipairs(cs) do
    p[#p + 1] = ("%%%d%%%s,%s"):format(#c.path, c.path, c.ss or 0) .. (c.to and "," .. c.to - (c.ss or 0) or "")
  end
  return "edl://" .. table.concat(p, ";")
end
function M.preview() local c = cur(); if c then mpv(M.mpv_args(c)) end end
function M.preview_all() mpv({ "mpv", M.edl(clips()) }) end

local function atempo(s)
  local f = {}
  while s > 2 do f[#f + 1] = "atempo=2"; s = s / 2 end
  while s < 0.5 do f[#f + 1] = "atempo=0.5"; s = s / 0.5 end
  f[#f + 1] = "atempo=" .. s
  return table.concat(f, ",")
end

function M.cmd(cs, out)
  local a, fg, cat, n = { "ffmpeg", "-y", "-hide_banner", "-loglevel", "error" }, {}, "", 0
  for i, c in ipairs(cs) do
    if c.ss then vim.list_extend(a, { "-ss", c.ss }) end
    if c.to then vim.list_extend(a, { "-to", c.to }) end
    vim.list_extend(a, { "-i", c.path })
    local v, au = n, n
    if c.mute or not has_audio(c.path) then
      vim.list_extend(a, { "-f", "lavfi", "-t", len(c), "-i", "anullsrc=r=48000:cl=stereo" })
      n = n + 1; au = n
    end
    n = n + 1
    local vf = ("[%d:v]setpts=(PTS-STARTPTS)/%s,scale=1280:720:force_original_aspect_ratio=decrease,"
      .. "pad=1280:720:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,format=yuv420p"):format(v, c.speed)
    if c.text then
      local f = vim.fn.tempname(); vim.fn.writefile({ c.text }, f)
      vf = vf .. (",drawtext=textfile=%s:fontcolor=white:fontsize=36:box=1:boxcolor=black@0.5"
        .. ":boxborderw=10:x=(w-tw)/2:y=h-th-40"):format(f)
    end
    fg[#fg + 1] = vf .. ("[v%d]"):format(i)
    fg[#fg + 1] = ("[%d:a]asetpts=PTS-STARTPTS,%s,volume=%s,aformat=sample_rates=48000:channel_layouts=stereo[a%d]")
      :format(au, atempo(c.speed), c.vol, i)
    cat = cat .. ("[v%d][a%d]"):format(i, i)
  end
  fg[#fg + 1] = cat .. ("concat=n=%d:v=1:a=1[v][a]"):format(#cs)
  vim.list_extend(a, { "-filter_complex", table.concat(fg, ";"), "-map", "[v]", "-map", "[a]",
    "-c:v", "libx264", "-preset", "veryfast", "-c:a", "aac", out })
  return a
end

function M.render(out)
  local stem = vim.fn.expand("%:p:r")
  out = (out and out ~= "") and out or (stem ~= "" and stem .. ".mp4" or "out.mp4")
  local err = {}
  vim.notify("VidRender: rendering " .. out)
  return vim.fn.jobstart(M.cmd(clips(), out), {
    stderr_buffered = true, on_stderr = function(_, d) err = d end,
    on_exit = function(_, code) vim.notify(code == 0 and "VidRender: done → " .. out
      or "VidRender failed:\n" .. table.concat(err, "\n"), code == 0 and 2 or 4) end })
end

function M.info()
  local c = cur(); local p = c and probe(c.path)
  if not p then return vim.notify("VidInfo: can't probe", 4) end
  local l = { ("%s  %.2fs"):format(vim.fn.fnamemodify(c.path, ":t"), tonumber(p.format.duration) or 0) }
  for _, s in ipairs(p.streams) do
    l[#l + 1] = s.codec_type == "video" and ("video %s %dx%d @ %s fps"):format(s.codec_name, s.width, s.height,
      vim.fn.eval((s.r_frame_rate:gsub("/", "*1.0/")))) or ("%s %s"):format(s.codec_type, s.codec_name)
  end
  vim.notify(table.concat(l, "\n"))
end

function M.attach(buf)
  local o = { buffer = buf }
  vim.keymap.set("n", "<leader>vp", M.preview, o); vim.keymap.set("n", "<leader>va", M.preview_all, o)
  vim.keymap.set("n", "<leader>vr", M.render, o); vim.keymap.set("n", "<leader>vi", M.info, o)
  vim.cmd([[syn match vedComment /^\s*#.*/ | syn match vedRange /\s\zs[0-9:.]*-[0-9:.]*\ze\(\s\|$\)/
    syn match vedOpt /\<\(speed\|vol\|text\)=\|\<mute\>/ | syn region vedStr start=/"/ end=/"/
    hi def link vedComment Comment | hi def link vedRange Number | hi def link vedOpt Keyword | hi def link vedStr String]])
end

function M.open(file)
  if file and file ~= "" then vim.cmd.edit(file) else vim.cmd.enew() end
  if vim.api.nvim_buf_line_count(0) == 1 and vim.api.nvim_get_current_line() == "" then
    vim.api.nvim_buf_set_lines(0, 0, -1, false,
      { "# path [start-end] [speed=1.5] [mute] [vol=0.5] [text=\"caption\"]", "# <leader>vp/va preview, vr render, vi info" })
  end
  M.attach(0)
end

return M
