local rg_opts = "--column --line-number --no-heading --color=always --smart-case --max-columns=4096 --fixed-strings"

return {
  "ibhagwan/fzf-lua",
  lazy = false,
  priority = 999,
  dependencies = { "nvim-tree/nvim-web-devicons" },
  keys = {
    { "<leader>gd", function() FzfLua.diagnostics_workspace() end, desc = "Workspace diagnostics" },
    { "<leader>d", function() FzfLua.diagnostics_document() end, desc = "Buffer diagnostics" },
    { "<leader>lr", function() FzfLua.lsp_references() end, desc = "References" },
    { "gr", function() FzfLua.lsp_references() end, desc = "References", nowait = true },
    { "gd", function() FzfLua.lsp_definitions() end, desc = "Go to definition" },
    {
      "<leader>f",
      function() FzfLua.files() end,
      desc = "Open file in workspace",
      noremap = true,
      silent = true,
    },
    {
      "<leader>gs",
      function() FzfLua.live_grep() end,
      desc = "Live Grep",
      noremap = true,
    },
    {
      "<leader>gw",
      function()
        local word = vim.fn.expand("<cword>")
        if word ~= "" then
          FzfLua.grep({ search = word, no_esc = true, rg_opts = rg_opts .. " --word-regexp -e" })
        end
      end,
      desc = "Grep Word",
      noremap = true,
    },
    {
      "<leader>b",
      function() FzfLua.buffers() end,
      desc = "Open buffers",
      noremap = true,
      silent = true,
    },
    {
      "<leader>q",
      function() FzfLua.quickfix() end,
      desc = "Quickfix List",
      noremap = true,
    },
    {
      "<leader>D",
      function() FzfLua.diagnostics_workspace() end,
      desc = "Workspace diagnostics",
    },
    {
      "<leader>gd",
      function() FzfLua.lsp_workspace_diagnostics() end,
      desc = "Workspace diagnostics",
    },
    {
      "<leader>d",
      function() FzfLua.lsp_document_diagnostics() end,
      desc = "Buffer diagnostics",
    },
    {
      "<leader>lr",
      function() FzfLua.lsp_references() end,
      desc = "References",
    },
    {
      "gr",
      function() FzfLua.lsp_references() end,
      desc = "References",
      nowait = true,
    },
    {
      "gd",
      function() FzfLua.lsp_definitions() end,
      desc = "Goto Definition",
    },
    {
      "<leader>r",
      function() FzfLua.resume() end,
      desc = "Resume Last Picker",
      noremap = true,
    },
    {
      "<leader>s",
      function() FzfLua.spell_suggest() end,
      desc = "Spell Suggestions",
      noremap = true,
    }
  },
  config = function()
    local fzf = require("fzf-lua")
    local smart_open = require("utils.smart_open")

    fzf.setup({
      grep = {
        prompt = "Grep (literal)> ",
        rg_opts = rg_opts .. " -e",
        actions = {
          ["ctrl-r"] = {
            fn = function(_, opts)
              local rg_opts = require("fzf-lua.utils").toggle_cmd_flag(opts.rg_opts, "--fixed-strings")
              opts.__call_fn(vim.tbl_deep_extend("force", {}, opts.__call_opts, {
                resume = true,
                rg_opts = rg_opts,
                prompt = rg_opts:find("--fixed-strings", 1, true) and "Grep (literal)> " or "Grep (regex)> ",
              }))
            end,
            desc = "Toggle regex",
          },
        },
      },
      actions = {
        files = {
          ["default"] = function(selected, opts)
            if #selected > 1 then
              fzf.actions.file_sel_to_qf(selected, opts)
            else
              smart_open.files(selected, opts)
            end
          end,
          ["ctrl-s"] = fzf.actions.file_split,
          ["ctrl-v"] = fzf.actions.file_vsplit,
          ["ctrl-t"] = fzf.actions.file_tabedit,
          ["ctrl-q"] = { fn = fzf.actions.file_sel_to_qf, prefix = "select-all" },
          ["alt-Q"] = fzf.actions.file_sel_to_ll,
        },
      },
      winopts = {
        treesitter = true,
        preview = {
          layout = "vertical"
        },
      },
      -- Keep Tree-sitter highlighting in file previews while leaving it off
      -- in the fzf results window (which previously failed on Ruby searches).
      previewers = {
        builtin = {
          treesitter = { enabled = true },
        },
      },
    })
    fzf.register_ui_select()
  end,
}
