-- RdSh5.nvim plugin entry point.
--
-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2025 dalmurii
--
-- Opt-in: call `require('rdsh5').setup()` (or `require('rdsh5').attach()`
-- from a lazy `ft=netrw` hook) to install the R/d/%/D keymaps on `:Ex`
-- directory listings.
--
-- This file intentionally does nothing on its own so that the keymaps never
-- appear unless the user asked for them.

if vim.g.loaded_rdsh5_nvim then
  return
end
vim.g.loaded_rdsh5_nvim = true

-- Expose a convenient command for users who prefer not to call setup() from Lua.
vim.api.nvim_create_user_command('RdSh5', function()
  require('rdsh5').setup()
end, { desc = 'Install RdSh5 keymaps for netrw listings' })
