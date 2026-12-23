-- ==========================================================================
-- Legend@Yuki // RED TEAM COMMAND & CONTROL v25.0 [STABILIZED]
-- ==========================================================================

-- 1. SYSTEM HARDENING (The Fundamentals)
vim.g.mapleader = " "
vim.opt.number = true
vim.opt.relativenumber = true
vim.opt.termguicolors = true
vim.opt.shiftwidth = 2
vim.opt.tabstop = 2
vim.opt.expandtab = true
vim.opt.cursorline = true
vim.opt.laststatus = 3
vim.opt.timeoutlen = 300
vim.opt.clipboard = "unnamedplus" -- Sync with system clipboard for easy C&C
vim.opt.undofile = true           -- Persistent undo, even after restart

-- GUI-like feel (terminal nvim, but behaves like a graphical IDE)
vim.opt.mouse = "a"               -- full mouse: click, drag-select, scroll, resize splits
vim.opt.mousemoveevent = true     -- hover events (bufferline close buttons, etc.)
vim.opt.signcolumn = "yes"        -- always-on gutter (git/diagnostics) — no text jump
vim.opt.scrolloff = 8             -- keep context around the cursor
vim.opt.smoothscroll = true       -- smooth <C-d>/<C-u> on wrapped lines (0.10+)
vim.opt.pumblend = 10             -- slight transparency on the completion popup
vim.opt.pumheight = 12            -- cap popup height
vim.opt.winminwidth = 5
vim.opt.splitkeep = "screen"
vim.opt.title = true              -- set the terminal window title to the file
vim.opt.fillchars = { eob = " ", fold = " ", foldopen = "▾", foldsep = " ", foldclose = "▸" }

-- lua/ sits next to this file in the repo; follow the real path so local
-- modules (gdbdap, fetch, launcher, nx11wm, nwc) work when only init.lua is symlinked
-- into ~/.config/nvim.
local repo = vim.fn.fnamemodify(vim.fn.resolve(debug.getinfo(1, "S").source:sub(2)), ":h")
if repo ~= "" and vim.fn.isdirectory(repo .. "/lua") == 1 then
  vim.opt.rtp:prepend(repo)
end

-- 2. THE PLUGINS (built-in vim.pack, Neovim 0.12+)
vim.api.nvim_create_autocmd("PackChanged", {
  callback = function(ev)
    local name, kind = ev.data.spec.name, ev.data.kind
    if name == "nvim-treesitter" and (kind == "install" or kind == "update") then
      if not ev.data.active then
        vim.cmd.packadd("nvim-treesitter")
      end
      vim.cmd("TSUpdate")
    end
  end,
})

vim.pack.add({
  -- THEME & HUD
  "https://github.com/folke/tokyonight.nvim",
  "https://github.com/folke/which-key.nvim",
  "https://github.com/nvim-tree/nvim-web-devicons",
  "https://github.com/nvimdev/dashboard-nvim",

  -- WEAPONRY
  "https://github.com/kdheepak/lazygit.nvim",
  "https://github.com/mikavilpas/yazi.nvim",
  "https://github.com/nvim-lua/plenary.nvim",
  { src = "https://github.com/nvim-telescope/telescope.nvim", version = "0.1.8" },
  { src = "https://github.com/nvim-treesitter/nvim-treesitter", version = "master" },
  "https://github.com/nvim-lualine/lualine.nvim",
  "https://github.com/nvim-tree/nvim-tree.lua",

  -- LSP + COMPLETION
  "https://github.com/williamboman/mason.nvim",
  "https://github.com/neovim/nvim-lspconfig",
  "https://github.com/hrsh7th/nvim-cmp",
  "https://github.com/hrsh7th/cmp-nvim-lsp",
  "https://github.com/hrsh7th/cmp-buffer",
  "https://github.com/L3MON4D3/LuaSnip",
  "https://github.com/saadparwaiz1/cmp_luasnip",

  -- DEBUGGER
  "https://github.com/nvim-neotest/nvim-nio",
  "https://github.com/mfussenegger/nvim-dap",
  "https://github.com/rcarriga/nvim-dap-ui",
  "https://github.com/theHamsta/nvim-dap-virtual-text",

  -- GUI-LIKE EYE CANDY
  "https://github.com/akinsho/bufferline.nvim",
  "https://github.com/MunifTanjim/nui.nvim",
  "https://github.com/rcarriga/nvim-notify",
  "https://github.com/folke/noice.nvim",
  "https://github.com/lukas-reineke/indent-blankline.nvim",
  "https://github.com/lewis6991/gitsigns.nvim",
  "https://github.com/stevearc/dressing.nvim",
  "https://github.com/petertriho/nvim-scrollbar",
  "https://github.com/karb94/neoscroll.nvim",
  "https://github.com/catgoose/nvim-colorizer.lua",
})

-- 3. PLUGIN CONFIGURATION

-- THEME: TokyoNight (The classic Red Team glow)
require("tokyonight").setup({
  style = "night",
  transparent = false,
  terminal_colors = true,
})
vim.cmd([[colorscheme tokyonight-night]])

-- THE HUD
require("which-key").setup()

-- THE DASHBOARD (Cleaned and re-tooled for pentesting)
require("dashboard").setup({
  theme = "doom",
  config = {
    header = {
      [[                                                       ]],
      [[  ███╗   ██╗███████╗ ██████╗ ██╗   ██╗██╗███╗   ███╗   ]],
      [[  ████╗  ██║██╔════╝██╔═══██╗██║   ██║██║████╗ ████║   ]],
      [[  ██╔██╗ ██║█████╗  ██║   ██║██║   ██║██║██╔████╔██║   ]],
      [[  ██║╚██╗██║██╔══╝  ██║   ██║╚██╗ ██╔╝██║██║╚██╔╝██║   ]],
      [[  ██║ ╚████║███████╗╚██████╔╝ ╚████╔╝ ██║██║ ╚═╝ ██║   ]],
      [[  ╚═╝  ╚═══╝╚══════╝ ╚═════╝   ╚═══╝  ╚═╝╚═╝     ╚═╝   ]],
      [[                (   Neovim, BTW   )                    ]],
      [[                                                       ]],
      [[              +-------------------------+              ]],
      [[              |         F U C K         |              ]],
      [[              |      V S   C O D E      |              ]],
      [[              +-------------------------+              ]],
      [[                                                       ]],
    },
    center = {
      { icon = '󰊄 ', desc = 'Target Search    ', action = 'Telescope find_files', key = 'f' },
      { icon = '󱎸 ', desc = 'Recent Intel     ', action = 'Telescope oldfiles', key = 'r' },
      { icon = ' ', desc = 'The Lab (Git)    ', action = 'LazyGit', key = 'g' },
      { icon = ' ', desc = 'Identity Config  ', action = 'e $MYVIMRC', key = 'c' },
      { icon = '󰓾 ', desc = 'Scan Local Net   ', action = 'ReconLocal', key = 'n' },
      { icon = '󰒲 ', desc = 'Shutdown Neovim  ', action = 'qa', key = 'q' },
    },
    footer = { "Mommy's talented little operator is live~" },
  },
})

-- WEAPONRY
vim.keymap.set("n", "<leader>gg", "<cmd>LazyGit<CR>", { desc = "LazyGit" })

-- FILE MANAGER: yazi over the current buffer's directory (<leader>y)
require("yazi").setup({
  open_for_directories = false,
  -- fill the whole nvim window (no small float) so it reads as a tiled pane
  floating_window_scaling_factor = 1.0,
  yazi_floating_window_border = "none",
})
vim.keymap.set("n", "<leader>y", "<cmd>Yazi<CR>", { desc = "Yazi (file's dir)" })

-- TREESITTER (pinned to 'master' for the classic configs.setup() API)
local ts_ok, ts_configs = pcall(require, "nvim-treesitter.configs")
if ts_ok then
  ts_configs.setup({
    ensure_installed = {
      "python", "lua", "bash", "nix", "rust", "zig", "c", "cpp",
      "vim", "vimdoc", "markdown", "markdown_inline", "json", "toml", "yaml",
    },
    auto_install = true,                -- pull a parser on demand (needs a C compiler)
    highlight = { enable = true },       -- the actual syntax colouring
    indent = { enable = true },
  })
else
  vim.schedule(function()
    vim.notify(
      "nvim-treesitter is not on the 'master' branch — run :lua vim.pack.update({ 'nvim-treesitter' })",
      vim.log.levels.WARN
    )
  end)
end

require("lualine").setup({ options = { theme = "tokyonight" } })

-- FILE BROWSER
require("nvim-tree").setup()
vim.keymap.set("n", "<leader>e", "<cmd>NvimTreeToggle<CR>", { desc = "File tree" })

-- LSP + COMPLETION (built-in LSP, Neovim 0.11+)
require("mason").setup()

-- Install the LSP binaries via mason's registry, by MASON package name.
-- (mason-lspconfig's ensure_installed validates lspconfig names and rejects
--  entries like "nixd"/"zls" across versions — this sidesteps that entirely.)
local mr = require("mason-registry")
local packages = {
  "lua-language-server", "pyright", "bash-language-server",
  "nixd", "rust-analyzer", "zls",
  "clangd",   -- C / C++
}
local function install_missing()
  for _, name in ipairs(packages) do
    local ok, pkg = pcall(mr.get_package, name)
    if ok and not pkg:is_installed() then pkg:install() end
  end
end
-- mason ships prebuilt glibc Linux binaries; they don't run on Termux/
-- Android (bionic libc). Skip auto-install there — install servers with
-- `pkg`/`npm`/`pip` instead and vim.lsp.enable picks them up from PATH.
if os.getenv("TERMUX_VERSION") then
  -- Termux: mason auto-install skipped (see above).
elseif mr.refresh then
  mr.refresh(install_missing)
else
  install_missing()
end

vim.lsp.config("*", { capabilities = require("cmp_nvim_lsp").default_capabilities() })

-- Teach lua_ls about the Neovim runtime: `vim` is a known global (no more
-- "Undefined global `vim`" spam) and the nvim API gets completion/docs.
vim.lsp.config("lua_ls", {
  settings = {
    Lua = {
      runtime = { version = "LuaJIT" },
      diagnostics = { globals = { "vim" } },
      workspace = {
        library = vim.api.nvim_get_runtime_file("", true),
        checkThirdParty = false,
      },
      telemetry = { enable = false },
    },
  },
})

vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(ev)
    local buf = ev.buf
    local map = function(k, v, d)
      vim.keymap.set("n", k, v, { buffer = buf, desc = d })
    end
    map("gd",         vim.lsp.buf.definition,    "Go to definition")
    map("gr",         vim.lsp.buf.references,    "References")
    map("gi",         vim.lsp.buf.implementation,"Go to implementation")
    map("K",          vim.lsp.buf.hover,         "Hover docs")
    map("<leader>rn", vim.lsp.buf.rename,        "Rename symbol")
    map("<leader>ca", vim.lsp.buf.code_action,   "Code action")
    map("<leader>dd", vim.diagnostic.open_float, "Diagnostics float")
    map("[d",         function() vim.diagnostic.jump({ count = -1 }) end, "Prev diagnostic")
    map("]d",         function() vim.diagnostic.jump({ count = 1 })  end, "Next diagnostic")
    map("<leader>dD", "<cmd>Telescope diagnostics<cr>", "Diagnostics list")  -- <leader>dl is the debug launch picker
  end,
})

vim.lsp.enable({ "lua_ls", "pyright", "bashls", "nixd", "rust_analyzer", "zls",
                 "clangd" })

vim.diagnostic.config({
  virtual_text    = { prefix = "●" },
  signs           = true,
  underline       = true,
  update_in_insert = false,
  severity_sort   = true,
  float           = { border = "rounded", source = true },
})

local cmp     = require("cmp")
local luasnip = require("luasnip")
cmp.setup({
  snippet = { expand = function(args) luasnip.lsp_expand(args.body) end },
  mapping = cmp.mapping.preset.insert({
    ["<C-Space>"] = cmp.mapping.complete(),
    ["<CR>"]      = cmp.mapping.confirm({ select = true }),
    ["<Tab>"]     = cmp.mapping(function(fallback)
      if cmp.visible() then cmp.select_next_item()
      elseif luasnip.expand_or_jumpable() then luasnip.expand_or_jump()
      else fallback() end
    end, { "i", "s" }),
    ["<S-Tab>"]   = cmp.mapping(function(fallback)
      if cmp.visible() then cmp.select_prev_item()
      else fallback() end
    end, { "i", "s" }),
  }),
  sources = {
    { name = "nvim_lsp" },
    { name = "luasnip" },
    { name = "buffer" },
  },
})

-- DEBUGGER: gdb DAP (no Mason; gdb 14+ `-i dap`, works on Termux)
-- F5 compiles the current C/C++/Rust file if needed, asks for args once,
-- and starts gdb in the file's directory. See lua/gdbdap.lua.
require("gdbdap").setup()
vim.keymap.set("n", "<leader>dc", function() require("gdbdap").f5() end, { desc = "Continue / Start" })
vim.keymap.set("n", "<leader>da", function() require("gdbdap").edit_args() end, { desc = "Debug args" })
vim.keymap.set("n", "<leader>dl", function() require("gdbdap").pick() end, { desc = "Debug launch..." })
vim.keymap.set("n", "<leader>db", function() require("dap").toggle_breakpoint() end, { desc = "Toggle breakpoint" })
vim.keymap.set("n", "<leader>dB", function()
  vim.ui.input({ prompt = "Breakpoint condition: " }, function(cond)
    if cond and cond ~= "" then require("dap").set_breakpoint(cond) end
  end)
end, { desc = "Conditional breakpoint" })
vim.keymap.set("n", "<leader>ds", function() require("dap").step_over() end, { desc = "Step over" })
vim.keymap.set("n", "<leader>di", function() require("dap").step_into() end, { desc = "Step into" })
vim.keymap.set("n", "<leader>do", function() require("dap").step_out() end, { desc = "Step out" })
vim.keymap.set("n", "<leader>dC", function() require("dap").run_to_cursor() end, { desc = "Run to cursor" })
vim.keymap.set("n", "<leader>du", function() require("dapui").toggle() end, { desc = "Toggle DAP UI" })
vim.keymap.set({ "n", "v" }, "<leader>de", function() require("dapui").eval() end, { desc = "Eval" })
vim.keymap.set("n", "<leader>dt", function() require("gdbdap").terminate() end, { desc = "Terminate" })
vim.keymap.set("n", "<F5>",  function() require("gdbdap").f5() end, { desc = "Continue / Start" })
vim.keymap.set("n", "<F10>", function() require("dap").step_over() end, { desc = "Step over" })
vim.keymap.set("n", "<F11>", function() require("dap").step_into() end, { desc = "Step into" })
vim.keymap.set("n", "<F12>", function() require("dap").step_out() end, { desc = "Step out" })

-- ======================================================================
-- GUI-LIKE EYE CANDY — terminal nvim that feels like a graphical IDE
-- ======================================================================

-- Buffer tabs across the top (like GUI editor tabs)
require("bufferline").setup({
  options = {
    diagnostics = "nvim_lsp",
    separator_style = "slant",
    offsets = { { filetype = "NvimTree", text = "Files", separator = true } },
  },
})
vim.keymap.set("n", "]b", "<cmd>BufferLineCycleNext<cr>", { desc = "Next buffer" })
vim.keymap.set("n", "[b", "<cmd>BufferLineCyclePrev<cr>", { desc = "Prev buffer" })

-- Fancy cmdline / messages / LSP popups + notifications (the big GUI feel)
require("notify").setup({ background_colour = "#1a1b26", stages = "fade_in_slide_out", timeout = 2500 })
vim.notify = require("notify")
require("noice").setup({
  lsp = {
    override = {
      ["vim.lsp.util.convert_input_to_markdown_lines"] = true,
      ["vim.lsp.util.stylize_markdown"] = true,
      ["cmp.entry.get_documentation"] = true,
    },
  },
  presets = {
    bottom_search = true,       -- classic bottom /search
    command_palette = true,     -- centered cmdline + popupmenu (GUI palette)
    long_message_to_split = true,
    lsp_doc_border = true,
  },
})

-- Indentation guides + active-scope highlight
require("ibl").setup({ indent = { char = "│" }, scope = { enabled = true, show_start = false } })

-- Git signs in the gutter (add / change / delete)
require("gitsigns").setup()

-- Scrollbar with diagnostic + git marks (GUI-style gutter minimap)
require("scrollbar").setup({ providers = { gitsigns = true } })

-- Smooth animated scrolling
require("neoscroll").setup()

-- Inline colour swatches for hex/rgb/hsl codes in EVERY file (not LSP-dependent,
-- so "#1a1b26" gets a swatch in Python, sh, kdl — anything, unlike lua_ls colours).
require("colorizer").setup({
  filetypes = { "*" },
  user_default_options = {
    names = false,                        -- don't colour the word "red"/"blue"
    RGB = true, RRGGBB = true, RRGGBBAA = true,
    rgb_fn = true, hsl_fn = true, css = true, css_fn = true,
    mode = "background",                  -- swatch = the hex code's background
  },
})

-- 4. RECON FUNCTIONS
vim.api.nvim_create_user_command("ReconLocal", function()
  vim.cmd("vsplit | terminal nmap -sn 192.168.1.0/24")
end, { desc = "Perform local network discovery" })

-- 5. THE TOKYO OVERRIDES (The Glow)
vim.api.nvim_set_hl(0, "DashboardHeader", { fg = "#bb9af7" })
vim.api.nvim_set_hl(0, "DashboardIcon", { fg = "#7aa2f7" })
vim.api.nvim_set_hl(0, "DashboardKey", { fg = "#9ece6a" })
vim.api.nvim_set_hl(0, "DashboardDesc", { fg = "#c0caf5" })
vim.api.nvim_set_hl(0, "DashboardFooter", { fg = "#565f89" })

-- 6. KEYMAPS (Pure Efficiency)
vim.keymap.set("n", "<leader>sc", "<cmd>e $MYVIMRC<CR>", { desc = "Edit Config" })
vim.keymap.set("n", "<leader>ff", "<cmd>Telescope find_files<cr>", { desc = "Find Files" })
vim.keymap.set("n", "<leader>fg", "<cmd>Telescope live_grep<cr>", { desc = "Grep Intel" })
vim.keymap.set("n", "<leader>bb", "<cmd>Telescope buffers<cr>", { desc = "List Buffers" })

-- Terminal Shortcuts
vim.keymap.set("n", "<leader>t", ":vsplit | term<CR>i", { desc = "Open Terminal" })
vim.keymap.set("t", "<Esc>", [[<C-><C-n>]], { desc = "Escape Terminal Mode" })

-- 7. FETCH (Neovim sysinfo) & LAUNCHER (Tokyo Night fuzzy finder — lua/launcher.lua)
require("fetch")
vim.api.nvim_create_user_command("Launcher", function(o) require("launcher").open_tui(o.args) end, {
  nargs = "?", complete = "shellcmd", desc = "Fuzzy-finder TUI launcher inside Neovim",
})
vim.keymap.set("n", "<leader>l", function() require("launcher").open_tui() end, { desc = "Launcher (TUI)" })

-- 7b. VIDEDIT (plain-text .ved timelines → mpv preview / ffmpeg render — lua/videdit.lua)
local function ved(f) return function(o) require("videdit")[f](o.args) end end
vim.api.nvim_create_user_command("VidEdit", ved("open"), { nargs = "?", complete = "file" })
vim.api.nvim_create_user_command("VidPreview", ved("preview"), {})
vim.api.nvim_create_user_command("VidPreviewAll", ved("preview_all"), {})
vim.api.nvim_create_user_command("VidRender", ved("render"), { nargs = "?", complete = "file" })
vim.api.nvim_create_user_command("VidInfo", ved("info"), {})
vim.api.nvim_create_autocmd({ "BufRead", "BufNewFile" }, { pattern = "*.ved",
  callback = function(e) require("videdit").attach(e.buf) end })

-- 8. NX11WM (Neovim X11 Window Manager — lua/nx11wm.lua)
-- Only stubs here: the module (and libX11) load on first :Nx11wm, so Neovim
-- without an X server never touches it.
vim.api.nvim_create_user_command("Nx11wm", function(o) require("nx11wm").cmd(o.fargs) end, {
  nargs = "*",
  desc = "X11 window manager: start|stop|status|next|prev|zoom|close|float|layout|view|send|nvim|term|launcher|spawn",
  complete = function(_, line)
    if #vim.split(line, "%s+") > 2 then return {} end
    return { "start", "stop", "status", "build", "next", "prev", "zoom", "close", "float", "layout",
      "view", "send", "nvim", "term", "launcher", "spawn", "grow", "shrink" }
  end,
})
vim.api.nvim_create_user_command("Nx11wmSpawn", function(o) require("nx11wm").cmd({ "spawn", o.args }) end, {
  nargs = "+", complete = "shellcmd", desc = "Run a program under the Neovim window manager",
})

-- 9. NWC (Neovim Wayland Compositor — lua/nwc.lua, C source embedded)
-- Stubs again: nothing loads until :Nwc. Inside the compositor $NWC_SOCK is
-- set, so the keys below work from the Neovim running in its foot window.
vim.api.nvim_create_user_command("Nwc", function(o) require("nwc").cmd(o.fargs) end, {
  nargs = "*",
  desc = "Wayland compositor: start|stop|status|build|next|prev|close|full|term|launcher|spawn|scale",
  complete = function(_, line)
    if #vim.split(line, "%s+") > 2 then return {} end
    return { "start", "stop", "status", "next", "prev", "close", "full", "term", "launcher", "spawn", "scale" }
  end,
})
vim.api.nvim_create_user_command("NwcSpawn", function(o) require("nwc").cmd({ "spawn", o.args }) end, {
  nargs = "+", complete = "shellcmd", desc = "Run a program under the Neovim Wayland compositor",
})
for key, sub in pairs({ j = "next", k = "prev", c = "close", f = "full", t = "term", d = "launcher", q = "stop" }) do
  vim.keymap.set("n", "<leader>w" .. key, function() require("nwc").cmd({ sub }) end, { desc = "Nwc " .. sub })
end
if vim.env.NWC_SOCK and vim.env.NWC_SOCK ~= "" then
  vim.schedule(function() require("nwc").register_nvim() end)
end
