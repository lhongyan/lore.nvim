if vim.g.loaded_lore_nvim then
  return
end
vim.g.loaded_lore_nvim = 1

vim.api.nvim_create_user_command("Lore", function(opts)
  if opts.bang then
    require("lore").open(nil, { extra_args = opts.args ~= "" and opts.args or nil })
  else
    require("lore").open(opts.args ~= "" and opts.args or nil)
  end
end, { nargs = "*", bang = true, desc = "Open lore TUI (optional initial query; bang passes raw CLI args)" })

vim.api.nvim_create_user_command("LoreToggle", function(opts)
  if opts.bang then
    require("lore").toggle(nil, { extra_args = opts.args ~= "" and opts.args or nil })
  else
    require("lore").toggle(opts.args ~= "" and opts.args or nil)
  end
end, { nargs = "*", bang = true, desc = "Toggle lore TUI" })

vim.api.nvim_create_user_command("LoreShow", function(opts)
  require("lore").show(opts.args ~= "" and opts.args or nil)
end, { nargs = "?", desc = "Preview a session as read-only Markdown (id/prefix, or last selected)" })

vim.api.nvim_create_user_command("LoreClose", function()
  require("lore").close()
end, { desc = "Close lore TUI window" })
