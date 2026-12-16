-- Headless test for the RdSh5 keymaps on Neovim 0.13's builtin nvim.dir
-- listing (`nvim .` / `:edit <dir>`).
--
-- Unlike netrw, nvim.dir opens listings from a `VimEnter` auto-cmd, which does
-- not fire in `--headless`. `nvim.dir.try_open()` lets us drive the same code
-- path synchronously.
--
-- Run with:
--   nvim --headless --clean -c 'set rtp+=.' \
--     -c 'lua require("tests.dir_spec").run()' -c 'qa!'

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

--- Force a re-render of the current nvim.dir listing (the DirReadPost path is
--- async, so give it a tick to land).
local function settle()
  vim.wait(300, function()
    return vim.api.nvim_buf_line_count(0) > 1
  end)
end

--- Move the cursor to the line showing `name`.
local function goto_entry(name)
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  for i, line in ipairs(lines) do
    if line:gsub('/$', '') == name then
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

  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. '/sub', 'p')
  vim.fn.writefile({ 'hello' }, dir .. '/alpha.txt')
  vim.fn.writefile({ 'x' }, dir .. '/sub/inner.txt')

  -- Open the listing the same way nvim.dir does for `nvim .`.
  require('nvim.dir').try_open(0, dir .. '/')
  settle()

  assert_eq(vim.bo.filetype, 'directory', 'ft is directory')
  assert_true(vim.b.nvim_dir ~= nil, 'nvim.dir state is present')
  assert_true(goto_entry('alpha.txt'), 'alpha.txt listed')

  local real_input, real_confirm = vim.fn.input, vim.fn.confirm
  local fake_input
  vim.fn.input = function()
    return fake_input
  end

  -- R -- rename alpha.txt -> gamma.txt
  fake_input = 'gamma.txt'
  rdsh5.rename()
  assert_eq(vim.fn.filereadable(dir .. '/gamma.txt'), 1, 'renamed file exists')
  assert_eq(vim.fn.filereadable(dir .. '/alpha.txt'), 0, 'old name gone')

  -- % -- new file
  fake_input = 'beta.txt'
  rdsh5.newfile()
  assert_eq(vim.fn.filereadable(dir .. '/beta.txt'), 1, 'new file created')

  -- d -- new directory
  fake_input = 'newdir'
  rdsh5.mkdir()
  assert_eq(vim.fn.isdirectory(dir .. '/newdir'), 1, 'new dir created')

  -- D -- recursive delete of sub (non-empty), with confirmation.
  assert_true(goto_entry('sub'), 'sub listed after refresh')
  vim.fn.confirm = function()
    return 1
  end
  rdsh5.delete()
  assert_eq(vim.fn.isdirectory(dir .. '/sub'), 0, 'recursive delete removed dir')

  -- Declining the confirmation must not delete.
  vim.fn.writefile({ 'keep me' }, dir .. '/keep.txt')
  vim.cmd('silent! edit ' .. vim.fn.fnameescape(dir .. '/'))
  settle()
  assert_true(goto_entry('keep.txt'), 'keep.txt listed')
  vim.fn.confirm = function()
    return 2
  end
  rdsh5.delete()
  assert_eq(vim.fn.filereadable(dir .. '/keep.txt'), 1, 'declined delete keeps file')

  vim.fn.input, vim.fn.confirm = real_input, real_confirm
  vim.fn.delete(dir, 'rf')
  print('rdsh5: nvim.dir tests passed')
end

return M
