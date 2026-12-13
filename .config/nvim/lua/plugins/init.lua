local verifying = vim.g.configs_verify == true
-- During installation only scripts/nvim/bootstrap.lua should install tools.
local auto_install = not verifying and vim.g.configs_bootstrap ~= true

return {
  {
    "MeanderingProgrammer/render-markdown.nvim",
    -- Let the plugin handle FileType. Lazy's replay runs Neovim 0.12's
    -- Markdown undo_ftplugin twice and leaves E31 in v:errmsg.
    config = function(_, opts)
      require("config.markdown_table_borders").setup()
      require("render-markdown").setup(opts)
    end,
    opts = {
      heading = { enabled = false },
      paragraph = { enabled = false },
      code = { enabled = false },
      dash = { enabled = false },
      bullet = { enabled = false },
      checkbox = { enabled = false },
      quote = { enabled = false },
      link = { enabled = false },
      sign = { enabled = false },
      pipe_table = { cell = "padded", wrap = true, render_modes = { "i" } },
      anti_conceal = { enabled = true },
    },
  },
  {
    "xiantang/darcula-dark.nvim",
    priority = 1000,
    config = function()
      vim.cmd.colorscheme("darcula-dark")
    end,
  },
  {
    "nvim-tree/nvim-web-devicons",
    lazy = true,
  },
  {
    "nvim-lualine/lualine.nvim",
    dependencies = {
      "nvim-tree/nvim-web-devicons",
    },
    config = function()
      require("lualine").setup({
        options = {
          theme = "auto",
          globalstatus = true,
          section_separators = { left = "", right = "" },
          component_separators = { left = "|", right = "|" },
        },
        sections = {
          lualine_a = { "mode" },
          lualine_b = { "branch", "diff", "diagnostics" },
          lualine_c = {
            {
              "filename",
              path = 1,
            },
          },
          lualine_x = { "encoding", "filetype" },
          lualine_y = { "progress" },
          lualine_z = { "location" },
        },
      })
    end,
  },
  {
    "echasnovski/mini.pairs",
    version = false,
    config = function()
      require("mini.pairs").setup()
    end,
  },
  {
    "brianhuster/live-preview.nvim",
    cmd = "LivePreview",
    config = function()
      require("config.live_preview").setup({
        dynamic_root = true,
      })
    end,
  },
  {
    "nvim-neo-tree/neo-tree.nvim",
    branch = "v3.x",
    dependencies = {
      "nvim-lua/plenary.nvim",
      "MunifTanjim/nui.nvim",
      "nvim-tree/nvim-web-devicons",
    },
    config = function()
      local tree = require("config.tree")
      local events = require("neo-tree.events")
      local fs_source = require("neo-tree.sources.filesystem")
      local renderer = require("neo-tree.ui.renderer")
      local utils = require("neo-tree.utils")

      require("neo-tree").setup({
        close_if_last_window = false,
        open_files_in_last_window = false,
        popup_border_style = "rounded",
        enable_git_status = true,
        enable_diagnostics = true,
        window = {
          position = "float",
          popup = {
            size = {
              height = "80%",
              width = "65%",
            },
            position = "50%",
          },
          mappings = {
            ["<leader>m"] = require("config.preview").open_tree_node,
          },
        },
        filesystem = {
          bind_to_cwd = false,
          window = {
            mappings = {
              -- Match Neo-tree's key exactly so the default cannot overwrite it.
              ["<cr>"] = tree.open_selected,
              ["o"] = { tree.open_selected, nowait = true },
              ["z"] = "none",
              ["zz"] = function()
                tree.scroll("zz")
              end,
              ["z."] = function()
                tree.scroll("z.")
              end,
              ["z<cr>"] = function()
                tree.scroll("z<CR>")
              end,
              ["я<cr>"] = function()
                tree.scroll("z<CR>")
              end,
              ["Р"] = "toggle_hidden", -- Russian layout for the built-in H
              ["x"] = "close_node",
              ["ч"] = "close_node",
              ["X"] = "cut_to_clipboard",
              ["Ч"] = "cut_to_clipboard",
              ["p"] = tree.focus_parent,
              ["з"] = tree.focus_parent,
              ["<leader>p"] = "paste_from_clipboard",
              ["."] = tree.set_root_and_tcd,
              ["<leader>cp"] = tree.copy_selected_path,
              ["oc"] = "none",
              ["od"] = "none",
              ["og"] = "none",
              ["om"] = "none",
              ["on"] = "none",
              ["os"] = "none",
              ["ot"] = "none",
              ["/"] = "none",
              ["g/"] = "fuzzy_finder",
            },
            fuzzy_finder_mappings = {
              ["<C-j>"] = tree.fuzzy_next_match,
              ["<C-k>"] = tree.fuzzy_prev_match,
            },
          },
          follow_current_file = {
            enabled = true,
          },
          filtered_items = {
            visible = true, -- Start with dotfiles shown; Neo-tree's H toggles them.
            hide_dotfiles = true,
            hide_gitignored = false,
          },
        },
      })

      local original_reset_search = fs_source.reset_search
      fs_source.reset_search = function(state, refresh, open_current_node)
        if not open_current_node then
          return original_reset_search(state, refresh, open_current_node)
        end

        require("neo-tree.sources.filesystem.lib.filter_external").cancel()
        state.fuzzy_finder_mode = nil
        state.use_fzy = nil
        state.fzy_sort_result_scores = nil
        state.sort_function_override = nil

        if refresh == nil then
          refresh = true
        end
        if state.open_folders_before_search then
          state.force_open_folders = vim.deepcopy(state.open_folders_before_search)
        else
          state.force_open_folders = nil
        end
        state.search_pattern = nil
        state.open_folders_before_search = nil

        local success, node = pcall(state.tree.get_node, state.tree)
        if not (success and node) then
          if refresh then
            require("neo-tree.sources.manager").refresh("filesystem")
          end
          return
        end

        local path = node:get_id()
        renderer.position.set(state, path)
        if node.type == "directory" then
          path = utils.remove_trailing_slash(path)
          fs_source.navigate(state, nil, path, function()
            pcall(renderer.focus_node, state, path, false)
          end)
        else
          tree.open_path(path)
          if refresh and state.current_position ~= "current" and state.current_position ~= "float" then
            fs_source.navigate(state, nil, path)
          end
        end

        if refresh then
          require("neo-tree.sources.manager").refresh("filesystem")
        end
      end

      local fuzzy_highlight_event = {
        event = events.AFTER_RENDER,
        id = "nvim-alt.neo-tree.fuzzy-highlight",
        handler = function(state)
          tree.highlight_fuzzy_matches(state)
        end,
      }
      pcall(events.unsubscribe, fuzzy_highlight_event)
      events.subscribe(fuzzy_highlight_event)
    end,
  },
  {
    "nvim-treesitter/nvim-treesitter",
    build = auto_install and ":TSUpdate" or nil,
    config = function()
      require("nvim-treesitter").setup({})
      if auto_install then require("config.tooling").install_treesitter() end
    end,
  },
  {
    "Saghen/blink.cmp",
    version = "*",
    opts = {
      -- Avoid Blink's automatic native library download during verification.
      fuzzy = verifying and { implementation = "lua" } or nil,
      keymap = {
        preset = "default",
        ["<C-j>"] = { "select_next", "fallback_to_mappings" },
        ["<C-k>"] = { "select_prev", "fallback_to_mappings" },
        ["<CR>"] = { "fallback" },
        ["<Tab>"] = { "select_and_accept", "fallback" },
      },
      completion = {
        documentation = {
          auto_show = true,
        },
        menu = {
          border = "rounded",
        },
      },
      sources = {
        default = { "path", "buffer" },
        per_filetype = {
          markdown = { inherit_defaults = true, "omni" },
        },
      },
    },
  },
}
