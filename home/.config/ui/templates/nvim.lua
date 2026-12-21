-- Desktop theme for Neovim, synced by apply-ui and live-reloaded on SIGUSR1.
local theme = "@theme_name@"
local c = {
	bg_main = "@bg_main@",
	bg_card = "@bg_card@",
	bg_hover = "@bg_hover@",
	bg_deep = "@bg_deep@",
	border = "@border@",
	selection = "@selection@",
	diff_add_bg = "@diff_add_bg@",
	diff_del_bg = "@diff_del_bg@",
	diff_chg_bg = "@diff_chg_bg@",
	diff_txt_bg = "@diff_txt_bg@",
	accent = "@accent_blue@",
	accent2 = "@accent_purple@",
	green = "@accent_green@",
	teal = "@teal@",
	pink = "@pink@",
	orange = "@orange@",
	warning = "@warning@",
	critical = "@critical@",
	text = "@text_main@",
	dim = "@text_dim@",
	muted = "@text_muted@",
}

local native = {
	github = "github_dark_default",
	catppuccin = "catppuccin-mocha",
	["tokyo-night"] = "tokyonight-night",
	gruvbox = "gruvbox",
	everforest = "everforest",
	kanagawa = "kanagawa",
	nord = "nord",
}

local function apply_palette()
	vim.cmd("highlight clear")
	if vim.fn.exists("syntax_on") == 1 then
		vim.cmd("syntax reset")
	end
	vim.o.termguicolors = true
	vim.o.background = "dark"
	vim.g.colors_name = "desktop-" .. theme

	local hi = function(group, spec)
		vim.api.nvim_set_hl(0, group, spec)
	end

	-- Editor UI (Ghostty's background-opacity-cells handles glass uniformly)
	hi("Normal", { fg = c.text, bg = c.bg_main })
	hi("NormalNC", { fg = c.text, bg = c.bg_main })
	hi("NormalSB", { fg = c.text, bg = c.bg_deep })
	hi("NormalFloat", { fg = c.text, bg = c.bg_deep })
	hi("FloatBorder", { fg = c.border, bg = c.bg_deep })
	hi("FloatTitle", { fg = c.accent, bg = c.bg_deep, bold = true })
	hi("CursorLine", { bg = c.bg_card })
	hi("CursorColumn", { bg = c.bg_card })
	hi("ColorColumn", { bg = c.bg_card })
	hi("CursorLineNr", { fg = c.accent, bold = true })
	hi("LineNr", { fg = c.muted })
	hi("SignColumn", { fg = c.muted, bg = c.bg_main })
	hi("EndOfBuffer", { fg = c.muted, bg = c.bg_main })
	hi("Visual", { bg = c.selection })
	hi("Search", { fg = c.bg_main, bg = c.warning })
	hi("IncSearch", { fg = c.bg_main, bg = c.accent, bold = true })
	hi("CurSearch", { fg = c.bg_main, bg = c.accent, bold = true })
	hi("MatchParen", { fg = c.orange, bg = c.bg_hover, bold = true })
	hi("Pmenu", { fg = c.text, bg = c.bg_card })
	hi("PmenuSel", { fg = c.accent, bg = c.bg_hover, bold = true })
	hi("PmenuSbar", { bg = c.bg_card })
	hi("PmenuThumb", { bg = c.border })
	hi("StatusLine", { fg = c.text, bg = c.bg_card })
	hi("StatusLineNC", { fg = c.muted, bg = c.bg_deep })
	hi("TabLine", { fg = c.dim, bg = c.bg_deep })
	hi("TabLineSel", { fg = c.accent, bg = c.bg_card, bold = true })
	hi("TabLineFill", { bg = c.bg_deep })
	hi("WinSeparator", { fg = c.border })
	hi("VertSplit", { fg = c.border })
	hi("Folded", { fg = c.dim, bg = c.bg_card })
	hi("FoldColumn", { fg = c.muted, bg = c.bg_main })
	hi("NonText", { fg = c.muted })
	hi("Whitespace", { fg = c.muted })
	hi("SpecialKey", { fg = c.muted })
	hi("Conceal", { fg = c.muted })
	hi("Directory", { fg = c.accent, bold = true })
	hi("Title", { fg = c.accent, bold = true })
	hi("Question", { fg = c.green })
	hi("MoreMsg", { fg = c.green })
	hi("ModeMsg", { fg = c.dim, bold = true })
	hi("ErrorMsg", { fg = c.critical, bold = true })
	hi("WarningMsg", { fg = c.warning, bold = true })

	-- Syntax
	hi("Comment", { fg = c.muted, italic = true })
	hi("Constant", { fg = c.orange })
	hi("String", { fg = c.green })
	hi("Character", { fg = c.green })
	hi("Number", { fg = c.orange })
	hi("Boolean", { fg = c.orange })
	hi("Float", { fg = c.orange })
	hi("Identifier", { fg = c.text })
	hi("Function", { fg = c.accent })
	hi("Statement", { fg = c.pink })
	hi("Conditional", { fg = c.pink })
	hi("Repeat", { fg = c.pink })
	hi("Label", { fg = c.pink })
	hi("Operator", { fg = c.teal })
	hi("Keyword", { fg = c.pink })
	hi("Exception", { fg = c.critical })
	hi("PreProc", { fg = c.accent2 })
	hi("Include", { fg = c.pink })
	hi("Define", { fg = c.accent2 })
	hi("Macro", { fg = c.accent2 })
	hi("Type", { fg = c.warning })
	hi("StorageClass", { fg = c.pink })
	hi("Structure", { fg = c.warning })
	hi("Typedef", { fg = c.warning })
	hi("Special", { fg = c.teal })
	hi("SpecialChar", { fg = c.orange })
	hi("Tag", { fg = c.accent })
	hi("Delimiter", { fg = c.dim })
	hi("Underlined", { fg = c.teal, underline = true })
	hi("Error", { fg = c.critical })
	hi("Todo", { fg = c.bg_main, bg = c.warning, bold = true })

	-- Treesitter
	hi("@comment", { link = "Comment" })
	hi("@keyword", { fg = c.pink })
	hi("@keyword.return", { fg = c.pink })
	hi("@keyword.function", { fg = c.pink })
	hi("@keyword.operator", { fg = c.pink })
	hi("@function", { fg = c.accent })
	hi("@function.builtin", { fg = c.teal })
	hi("@function.method", { fg = c.accent })
	hi("@variable", { fg = c.text })
	hi("@variable.builtin", { fg = c.critical })
	hi("@variable.parameter", { fg = c.dim })
	hi("@variable.member", { fg = c.teal })
	hi("@property", { fg = c.teal })
	hi("@string", { fg = c.green })
	hi("@string.escape", { fg = c.orange })
	hi("@string.special", { fg = c.teal })
	hi("@number", { fg = c.orange })
	hi("@boolean", { fg = c.orange })
	hi("@constant", { fg = c.orange })
	hi("@constant.builtin", { fg = c.orange })
	hi("@type", { fg = c.warning })
	hi("@type.builtin", { fg = c.warning })
	hi("@constructor", { fg = c.warning })
	hi("@operator", { fg = c.teal })
	hi("@punctuation.delimiter", { fg = c.dim })
	hi("@punctuation.bracket", { fg = c.dim })
	hi("@tag", { fg = c.pink })
	hi("@tag.attribute", { fg = c.warning })
	hi("@tag.delimiter", { fg = c.dim })
	hi("@markup.heading", { fg = c.accent, bold = true })
	hi("@markup.strong", { bold = true })
	hi("@markup.italic", { italic = true })
	hi("@markup.link", { fg = c.teal, underline = true })
	hi("@markup.raw", { fg = c.green })
	hi("@diff.plus", { fg = c.green })
	hi("@diff.minus", { fg = c.critical })
	hi("@diff.delta", { fg = c.warning })

	-- Diagnostics & LSP
	hi("DiagnosticError", { fg = c.critical })
	hi("DiagnosticWarn", { fg = c.warning })
	hi("DiagnosticInfo", { fg = c.teal })
	hi("DiagnosticHint", { fg = c.accent2 })
	hi("DiagnosticUnderlineError", { sp = c.critical, undercurl = true })
	hi("DiagnosticUnderlineWarn", { sp = c.warning, undercurl = true })
	hi("DiagnosticUnderlineInfo", { sp = c.teal, undercurl = true })
	hi("DiagnosticUnderlineHint", { sp = c.accent2, undercurl = true })
	hi("LspReferenceText", { bg = c.bg_hover })
	hi("LspReferenceRead", { bg = c.bg_hover })
	hi("LspReferenceWrite", { bg = c.bg_hover })
	hi("LspInlayHint", { fg = c.muted, italic = true })

	-- Git & diffs (tinted backgrounds only so syntax highlighting stays intact)
	hi("DiffAdd", { bg = c.diff_add_bg })
	hi("DiffChange", { bg = c.diff_chg_bg })
	hi("DiffDelete", { bg = c.diff_del_bg })
	hi("DiffText", { bg = c.diff_txt_bg })
	hi("Added", { fg = c.green })
	hi("Changed", { fg = c.warning })
	hi("Removed", { fg = c.critical })
	hi("GitSignsAdd", { fg = c.green })
	hi("GitSignsChange", { fg = c.warning })
	hi("GitSignsDelete", { fg = c.critical })

	-- LazyVim / Snacks / UI plugins
	hi("SnacksDashboardHeader", { fg = c.accent, bold = true })
	hi("SnacksDashboardKey", { fg = c.orange, bold = true })
	hi("SnacksDashboardIcon", { fg = c.accent2 })
	hi("SnacksDashboardDesc", { fg = c.text })
	hi("SnacksDashboardFooter", { fg = c.dim })
	hi("SnacksPicker", { fg = c.text, bg = c.bg_deep })
	hi("SnacksPickerList", { fg = c.text, bg = c.bg_deep })
	hi("SnacksPickerBorder", { fg = c.border, bg = c.bg_deep })
	hi("SnacksPickerInput", { fg = c.text, bg = c.bg_deep })
	hi("SnacksPickerInputBorder", { fg = c.border, bg = c.bg_deep })
	hi("WhichKey", { fg = c.accent })
	hi("WhichKeyGroup", { fg = c.pink })
	hi("WhichKeyDesc", { fg = c.text })
	hi("NeoTreeNormal", { fg = c.text, bg = c.bg_deep })
	hi("NeoTreeNormalNC", { fg = c.text, bg = c.bg_deep })
	hi("NeoTreeEndOfBuffer", { fg = c.bg_deep, bg = c.bg_deep })
	hi("NeoTreeDirectoryName", { fg = c.accent })
	hi("NeoTreeDirectoryIcon", { fg = c.accent })
	hi("TelescopeNormal", { fg = c.text, bg = c.bg_deep })
	hi("TelescopeBorder", { fg = c.border, bg = c.bg_deep })

	-- Terminal ANSI palette
	local term = {
		c.bg_main, c.critical, c.green, c.warning, c.accent, c.accent2, c.teal, c.dim,
		c.dim, c.critical, c.green, c.warning, c.accent, c.accent2, c.teal, c.text,
	}
	for i, hex in ipairs(term) do
		vim.g["terminal_color_" .. (i - 1)] = hex
	end

	vim.api.nvim_exec_autocmds("ColorScheme", { modeline = false })
end

local cs = native[theme]
if not (cs and (vim.g.colors_name == cs or pcall(vim.cmd.colorscheme, cs))) then
	apply_palette()
end

-- Live reload when apply-ui switches themes.
local aug = vim.api.nvim_create_augroup("DesktopUiTheme", { clear = true })
vim.api.nvim_create_autocmd("Signal", {
	group = aug,
	pattern = "SIGUSR1",
	callback = function()
		vim.schedule(function()
			local path = vim.fn.stdpath("config") .. "/after/plugin/ui.lua"
			if vim.uv.fs_stat(path) then
				pcall(dofile, path)
			end
		end)
	end,
})
