-- Snacks explorer: show gitignored files by default. Snacks already draws them
-- greyed out (SnacksPickerPathIgnored -> NonText). `I` still toggles them off.
return {
  "folke/snacks.nvim",
  opts = {
    picker = {
      sources = {
        explorer = {
          ignored = true,
        },
      },
    },
  },
}
