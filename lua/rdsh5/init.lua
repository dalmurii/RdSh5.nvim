-- RdSh5.nvim
--
-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2025 dalmurii
--
-- R, d, % in newer neovim.
--
-- A small replacement for netrw's builtin R/d/%/D keymaps. It acts on the
-- entry under the cursor in a `:Ex` (netrw) directory listing:
--
--   R  rename the entry under the cursor
--   d  create a new directory in the listing's root
--   %  create a new file in the listing's root
--   D  recursively delete the entry under the cursor (with confirmation)
--
-- Netrw is left in charge of the buffer; we only add keymaps and refresh the
-- listing after a mutation.

local M = {}

local defaults = {
  -- Keys installed on `ft=netrw` buffers. Set a mapping to `false` to disable it.
  mappings = {
    rename = 'R',
    mkdir = 'd',
    newfile = '%',
    delete = 'D',
  },
  -- Ask before a recursive delete.
  confirm_delete = true,
  -- Optional callback invoked after a successful mutation:
  -- `function(action, path)` where `action` is "rename" | "mkdir" | "newfile" | "delete".
  on_change = nil,
}

local opts = vim.deepcopy(defaults)

--- Entry under the cursor, resolved against the listing root.
--- Returns nil when the cursor is not on a real entry (banner, `../`, `./`).
--- @return string|nil full path
--- @return string|nil basename (with netrw's `@`/`*` suffixes stripped)
local function entry_under_cursor()
  local root = vim.b.netrw_curdir
  if not root or root == '' then
    return nil, nil
  end

  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local bannercnt = tonumber(vim.b.netrw_bannercnt or vim.g.netrw_bannercnt) or 0
  if lnum <= bannercnt then
    return nil, nil
  end

  local line = vim.api.nvim_buf_get_lines(0, lnum - 1, lnum, false)[1]
  if not line then
    return nil, nil
  end

  -- Strip netrw's mail-style annotations: `*` executable, `@` symlink, `|` viminfo.
  local name = line:gsub('[%*@|]$', '')
  if name == '' or name == '../' or name == './' then
    return nil, nil
  end

  -- Directory entries carry a trailing slash; the path itself is the same.
  name = name:gsub('/$', '')
  if name == '..' or name == '.' then
    return nil, nil
  end

  return root .. '/' .. name, name
end

--- Refresh the netrw listing in a window showing it (or the current one).
--- Returns the cursor line number to restore afterwards, or nil.
--- @param buf integer
--- @return integer|nil
local function refresh(buf)
  local win = vim.fn.win_findbuf(buf)[1]
  if not win then
    return nil
  end
  local lnum = vim.fn.getcurpos(win)[2]
  vim.api.nvim_win_call(win, function()
    local dir = vim.b[buf].netrw_curdir
    if dir and dir ~= '' then
      vim.cmd(('silent! Explore %s'):format(vim.fn.fnameescape(dir)))
    end
  end)
  return lnum
end

--- Sibling-safe path check: reject anything escaping the listing root.
--- @param root string
--- @param name string
local function validate_name(root, name)
  if name == '' or name == '.' or name == '..' then
    return false
  end
  if name:find('/') or name:find('\\') then
    return false
  end
  return true
end

--- Prompt for a single name; returns nil when cancelled/empty.
local function prompt(label, default)
  local v = vim.fn.input({
    prompt = label .. ': ',
    default = default or '',
  })
  if v == nil or v == '' then
    return nil
  end
  return v
end

local function notify(msg)
  vim.notify('rdsh5: ' .. msg, vim.log.levels.INFO)
end

local function post(action, path)
  -- The buffer the key was pressed in is the one to refresh. When the actions
  -- are invoked from Lua tests (or another window) the netrw buffer may not be
  -- the current one, so search for it.
  local buf = vim.api.nvim_get_current_buf()
  if vim.bo[buf].filetype ~= 'netrw' then
    local found = nil
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].filetype == 'netrw' then
        found = b
        break
      end
    end
    if found then
      buf = found
    end
  end

  local ok, lnum = pcall(refresh, buf)
  if not ok then
    vim.notify('rdsh5: refresh failed: ' .. tostring(lnum), vim.log.levels.WARN)
  elseif lnum then
    -- Keep the cursor on a valid entry after the listing changed.
    local total = vim.api.nvim_buf_line_count(buf)
    local target = math.min(lnum, total)
    local win = vim.fn.win_findbuf(buf)[1]
    if win and target > 0 then
      vim.api.nvim_win_set_cursor(win, { target, 0 })
    end
  end

  if type(opts.on_change) == 'function' then
    pcall(opts.on_change, action, path)
  end
end

--- R -- rename the entry under the cursor.
function M.rename()
  local root = vim.b.netrw_curdir
  local path, name = entry_under_cursor()
  if not path then
    return notify('no entry under the cursor')
  end

  local newname = prompt('Rename', name)
  if not newname or not validate_name(root, newname) then
    return
  end
  if newname == name then
    return
  end

  local ok, err = vim.uv.fs_rename(path, root .. '/' .. newname)
  if not ok then
    return notify('rename failed: ' .. tostring(err))
  end
  post('rename', root .. '/' .. newname)
end

--- d -- create a new directory in the listing's root.
function M.mkdir()
  local root = vim.b.netrw_curdir
  if not root or root == '' then
    return notify('not a directory listing')
  end

  local name = prompt('New directory')
  if not name or not validate_name(root, name) then
    return
  end

  local target = root .. '/' .. name
  local ok, err = vim.uv.fs_mkdir(target, 493) -- 0755
  if not ok then
    return notify('mkdir failed: ' .. tostring(err))
  end
  post('mkdir', target)
end

--- % -- create a new file in the listing's root.
function M.newfile()
  local root = vim.b.netrw_curdir
  if not root or root == '' then
    return notify('not a directory listing')
  end

  local name = prompt('New file')
  if not name or not validate_name(root, name) then
    return
  end

  local target = root .. '/' .. name
  local fd, err = vim.uv.fs_open(target, 'wx', 420) -- 0644; fail if it exists
  if not fd then
    -- wx fails on existing files; fall back to opening for append ("touch").
    local fd2, err2 = vim.uv.fs_open(target, 'a', 420)
    if not fd2 then
      return notify('new file failed: ' .. tostring(err2 or err))
    end
    vim.uv.fs_close(fd2)
  else
    vim.uv.fs_close(fd)
  end
  post('newfile', target)
end

--- D -- recursively delete the entry under the cursor.
function M.delete()
  local path, name = entry_under_cursor()
  if not path then
    return notify('no entry under the cursor')
  end

  if opts.confirm_delete then
    local choice = vim.fn.confirm(
      ('Delete "%s" recursively?'):format(name),
      '&Yes\n&No',
      2
    )
    if choice ~= 1 then
      return
    end
  end

  local ok, err = vim.uv.fs_rmdir(path)
  if not ok then
    -- fs_rmdir only removes empty directories.
    local st, sterr = vim.uv.fs_stat(path)
    if not st then
      return notify('delete failed: ' .. tostring(sterr or err))
    end
    if st.type == 'directory' then
      local n = vim.fn.delete(path, 'rf')
      if n ~= 0 then
        return notify('delete failed: ' .. tostring(err))
      end
    else
      local unlinked, uerr = vim.uv.fs_unlink(path)
      if not unlinked then
        return notify('delete failed: ' .. tostring(uerr or err))
      end
    end
  end
  post('delete', path)
end

--- Install the buffer-local keymaps for `ft=netrw`.
---
--- Netrw's `s:NetrwMaps()` runs *after* the `FileType netrw` event and does
--- `nnoremap <buffer> R`, `d`, `D`, `%` unconditionally (unlike `%`'s guarded
--- path, `R`/`d`/`D` are not wrapped in `hasmapto()`). So a single FileType
--- attach gets overwritten right away. We therefore re-assert the maps on
--- every listing completion, which is also when netrw restores its own.
--- @param buf integer
function M.attach(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(buf) or vim.bo[buf].filetype ~= 'netrw' then
    return
  end

  local maps = opts.mappings
  local specs = {
    { maps.rename, M.rename, 'rdsh5: rename entry' },
    { maps.mkdir, M.mkdir, 'rdsh5: new directory' },
    { maps.newfile, M.newfile, 'rdsh5: new file' },
    { maps.delete, M.delete, 'rdsh5: recursive delete' },
  }

  for _, spec in ipairs(specs) do
    local lhs = spec[1]
    if lhs and lhs ~= '' then
      vim.keymap.set('n', lhs, spec[2], {
        buffer = buf,
        silent = true,
        desc = spec[3],
      })
    end
  end
end

--- Setup: install the autocmds that (re)attach the maps to netrw buffers.
--- @param user? table
function M.setup(user)
  opts = vim.tbl_deep_extend('force', vim.deepcopy(defaults), user or {})

  local group = vim.api.nvim_create_augroup('RdSh5', { clear = true })

  -- FileType is the first chance; netrw usually overwrites the maps later.
  vim.api.nvim_create_autocmd('FileType', {
    group = group,
    pattern = 'netrw',
    callback = function(ev)
      M.attach(ev.buf)
    end,
  })

  -- Every listing (re)build ends by running netrw's own map setup. Re-assert
  -- ours after the buffer has settled: BufWinEnter fires when the listing is
  -- shown, and the CursorHold fallback catches listings netrw redraws in
  -- place without a BufWinEnter.
  vim.api.nvim_create_autocmd({ 'BufWinEnter', 'BufEnter' }, {
    group = group,
    pattern = '*',
    callback = function(ev)
      if vim.bo[ev.buf].filetype == 'netrw' then
        M.attach(ev.buf)
      end
    end,
  })

  -- Also attach to netrw buffers that already exist (e.g. lazy `setup()`).
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == 'netrw' then
      M.attach(buf)
    end
  end
end

return M
