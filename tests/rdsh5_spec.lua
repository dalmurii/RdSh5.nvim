-- Headless smoke test for the RdSh5 netrw keymaps.
--
-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2025 dalmurii
--
-- Run with:
--   nvim --headless --clean -c 'set rtp+=.' \
--     -c 'lua require("tests.rdsh5_spec").run()' -c 'qa!'
--
-- The interactive parts (rename/mkdir/newfile) are exercised by stubbing the
-- prompt function; delete confirmation is driven through `feedkeys`.

local M = {}

local function assert_eq(got, want, what)
  if got ~= want then
    error(('assertion failed: %s\n  got:  %s\n  want: %s'):format(what, vim.inspect(got), vim.inspect(want)))
  end
end

local function assert_true(v, what)
  if not v then
    error(('assertion failed: %s (got %s)'):format(what, vim.inspect(v)))
  end
end

--- Move the cursor to the line showing `name` in the netrw buffer.
local function goto_entry(name)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  for i, line in ipairs(lines) do
    if line:gsub('[%*@|]$', ''):gsub('/$', '') == name then
      vim.api.nvim_win_set_cursor(0, { i, 0 })
      return true
    end
  end
  return false
end

function M.run()
  vim.o.swapfile = false
  vim.o.hidden = true

  local rdsh5 = require('rdsh5')
  rdsh5.setup()

  -- Work in a scratch directory.
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, 'p')
  vim.fn.writefile({ 'hello' }, dir .. '/alpha.txt')

  -- Open :Ex on the directory (explicitly: with --clean, `edit dir/` does
  -- not autoload netrw the way a normal config does).
  vim.cmd('Ex ' .. vim.fn.fnameescape(dir))

  assert_eq(vim.bo.filetype, 'netrw', 'ft is netrw')
  assert_true(vim.fn.maparg('R', 'n') ~= '', 'R has a mapping')
  assert_true(vim.fn.maparg('d', 'n') ~= '', 'd has a mapping')
  assert_true(vim.fn.maparg('%', 'n') ~= '', '% has a mapping')
  assert_true(vim.fn.maparg('D', 'n') ~= '', 'D has a mapping')

  -- Pretend an interactive answer was typed.
  local fake_input = nil
  local real_input = vim.fn.input
  vim.fn.input = function()
    return fake_input
  end

  -- % -- new file
  fake_input = 'beta.txt'
  vim.fn.maparg('%', 'n')
  require('rdsh5').newfile()
  assert_eq(vim.fn.filereadable(dir .. '/beta.txt'), 1, 'new file created')

  -- d -- new directory
  fake_input = 'subdir'
  require('rdsh5').mkdir()
  assert_eq(vim.fn.isdirectory(dir .. '/subdir'), 1, 'new dir created')

  -- R -- rename alpha.txt -> gamma.txt
  assert_true(goto_entry('alpha.txt'), 'alpha.txt listed')
  fake_input = 'gamma.txt'
  require('rdsh5').rename()
  assert_eq(vim.fn.filereadable(dir .. '/gamma.txt'), 1, 'renamed file exists')
  assert_eq(vim.fn.filereadable(dir .. '/alpha.txt'), 0, 'old name gone')

  -- D -- recursive delete of a non-empty directory.
  vim.fn.writefile({ 'x' }, dir .. '/subdir/inner.txt')
  vim.cmd('silent! Ex ' .. vim.fn.fnameescape(dir))
  assert_true(goto_entry('subdir'), 'subdir listed')

  -- confirm_delete is on by default; stub `confirm` to answer "Yes".
  local real_confirm = vim.fn.confirm
  vim.fn.confirm = function()
    return 1
  end
  require('rdsh5').delete()
  vim.fn.confirm = real_confirm

  assert_eq(vim.fn.isdirectory(dir .. '/subdir'), 0, 'recursive delete removed dir')

  -- Declining the confirmation must not delete.
  vim.fn.writefile({ 'keep me' }, dir .. '/keep.txt')
  vim.cmd('silent! Ex ' .. vim.fn.fnameescape(dir))
  assert_true(goto_entry('keep.txt'), 'keep.txt listed')
  vim.fn.confirm = function()
    return 2
  end
  require('rdsh5').delete()
  vim.fn.confirm = real_confirm
  assert_eq(vim.fn.filereadable(dir .. '/keep.txt'), 1, 'declined delete keeps file')

  vim.fn.input = real_input
  vim.fn.delete(dir, 'rf')
  print('rdsh5: all tests passed')
end

return M
