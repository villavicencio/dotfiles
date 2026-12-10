return {
  {
    "stevearc/conform.nvim",
    opts = require "configs.conform",
  },

  {
    "neovim/nvim-lspconfig",
    config = function()
      require "configs.lspconfig"
    end,
  },

  -- NvChad pulls cmp-async-path from codeberg.org, which a corporate proxy
  -- answers with 403, so the headless bootstrap fails on it. The same-named
  -- spec here replaces the url with the GitHub copy (archived, last push
  -- 2024-02-02, still works). lazy-lock.json pins that repo's main tip.
  {
    "hrsh7th/nvim-cmp",
    dependencies = {
      { "FelipeLema/cmp-async-path", url = "https://github.com/FelipeLema/cmp-async-path.git" },
    },
  },
}
