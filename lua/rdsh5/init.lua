-- RdSh5.nvim
--
-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2025 dalmurii
--
-- R, d, % in newer neovim.
--
-- A small replacement for the builtin R/d/%/D keymaps of Neovim's directory
-- listings. It works on both listing implementations:
--
--   * netrw    -- `:Ex` in a config that still ships netrw (`ft=netrw`)
--   * nvim.dir -- Neovim 0.13's builtin listing, `nvim .` / `:edit <dir>`
--                 (`ft=directory`, `b:nvim_dir`)
--
-- and acts on the entry under the cursor:
--
--   R  rename the entry under the cursor
--   d  create a new directory in the listing's root
--   %  create a new file in the listing's root
--   D  recursively delete the entry under the cursor (with confirmation)
--
-- The listing buffer stays owned by netrw / nvim.dir; we only add keymaps and
-- ask it to redraw after a mutation.

local M = {}

local defaults = {
  -- Keys installed on listing buffers. Set a mapping to `false` to disable it.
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

----------------------------------------------------------------------------
-- Listings
----------------------------------------------------------------------------

-- Which kind of listing a buffer is, if any.
--- @param buf integer
--- @return 'netrw'|'nvim-dir'|nil
local function listing_kind(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return nil
  end
  if vim.bo[buf].filetype == 'netrw' then
    return 'netrw'
  end
  -- nvim.dir marks its buffers with `b:nvim_dir` (a state table).
  if vim.b[buf].nvim_dir ~= nil then
    return 'nvim-dir'
  end
  return nil
end

-- Root directory of a listing buffer.
--- @param buf integer
--- @return string|nil
local function listing_root(buf)
  if listing_kind(buf) == 'netrw' then
    local root = vim.b[buf].netrw_curdir
    if root and root ~= '' then
      return root
    end
    return nil
  end
  if listing_kind(buf) == 'nvim-dir' then
    local name = vim.api.nvim_buf_get_name(buf)
    if name ~= '' then
      return name
    end
  end
  return nil
end

-- Entry name from a listing line. Returns nil for lines that are not entries
-- (netrw's banner, `../`, `./`, nvim.dir's empty placeholder line).
--- @param line string|nil
--- @param kind 'netrw'|'nvim-dir'
--- @return string|nil
local function entry_name(line, kind)
  if not line or line == '' then
    return nil
  end
  if kind == 'nvim-dir' then
    if line == '' then
      return nil
    end
    -- nvim.dir renders `name/` for directories, `name` for files.
    return (line:gsub('/$', ''))
  end

  -- netrw: strip mail-style annotations `*` executable, `@` symlink, `|` viminfo.
  local name = line:gsub('[%*@|]$', '')
  if name == '' or name == '../' or name == './' then
    return nil
  end
  name = name:gsub('/$', '')
  if name == '..' or name == '.' then
    return nil
  end
  return name
end

-- Resolve the entry under the cursor. Returns nil for non-entry lines.
--- @param buf integer
--- @return string|nil full path
--- @return string|nil basename
local function entry_under_cursor(buf)
  local kind = listing_kind(buf)
  local root = listing_root(buf)
  if not kind or not root then
    return nil, nil
  end

  local lnum = vim.api.nvim_win_get_cursor(0)[1]

  if kind == 'netrw' then
    -- Skip netrw's header banner.
    local bannercnt = tonumber(vim.b[buf].netrw_bannercnt or vim.g.netrw_bannercnt) or 0
    if lnum <= bannercnt then
      return nil, nil
    end
  end

  local line = vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1]
  local name = entry_name(line, kind)
  if not name then
    return nil, nil
  end

  return root .. '/' .. name, name
end

-- Ask a listing buffer to redraw itself. Returns the cursor line to restore.
--- @param buf integer
--- @return integer|nil
local function refresh_listing(buf)
  local win = vim.fn.win_findbuf(buf)[1]
  if not win then
    return nil
  end
  local lnum = vim.fn.getcurpos(win)[2]
  local kind = listing_kind(buf)

  vim.api.nvim_win_call(win, function()
    if kind == 'netrw' then
      local dir = vim.b[buf].netrw_curdir
      if dir and dir ~= '' then
        vim.cmd(('silent! Explore %s'):format(vim.fn.fnameescape(dir)))
      end
    elseif kind == 'nvim-dir' then
      local dir = vim.api.nvim_buf_get_name(buf)
      if dir ~= '' then
        vim.cmd(('silent! edit %s'):format(vim.fn.fnameescape(dir)))
      end
    end
  end)

  return lnum
end

----------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------

--- Sibling-safe path check: reject anything escaping the listing root.
--- @param name string
--- @return boolean
local function validate_name(name)
  if name == '' or name == '.' or name == '..' then
    return false
  end
  if name:find('/') or name:find('\\') then
    return false
  end
  return true
end

--- Prompt for a single name; returns nil when cancelled/empty.
--- @param label string
--- @param default? string
--- @return string|nil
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

--- @param msg string
local function notify(msg)
  vim.notify('rdsh5: ' .. msg, vim.log.levels.INFO)
end

--- Refresh the listing that was mutated, then run the optional callback.
--- @param action string
--- @param path string
--- @param buf integer
local function post(action, path, buf)
  local ok, lnum = pcall(refresh_listing, buf)
  if not ok then
    vim.notify('rdsh5: refresh failed: ' .. tostring(lnum), vim.log.levels.WARN)
  elseif lnum then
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

-- Buffer to operate on: the current one when it is a listing, otherwise a
-- loaded listing buffer found among the buffers (covers actions invoked from
-- another window or from Lua).
--- @return integer|nil
local function target_buf()
  local buf = vim.api.nvim_get_current_buf()
  if listing_kind(buf) then
    return buf
  end
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and listing_kind(b) then
      return b
    end
  end
  return nil
end

local function require_entry(buf)
  if not buf then
    notify('not a directory listing')
    return nil, nil, nil
  end
  local path, name = entry_under_cursor(buf)
  if not path then
    notify('no entry under the cursor')
    return nil, nil, nil
  end
  return path, name, buf
end

----------------------------------------------------------------------------
-- Actions
----------------------------------------------------------------------------

--- R -- rename the entry under the cursor.
function M.rename()
  local buf = target_buf()
  local root = buf and listing_root(buf)
  local path, name, b = require_entry(buf)
  if not path then
    return
  end

  local newname = prompt('Rename', name)
  if not newname or not validate_name(newname) then
    return
  end
  if newname == name then
    return
  end

  local ok, err = vim.uv.fs_rename(path, root .. '/' .. newname)
  if not ok then
    return notify('rename failed: ' .. tostring(err))
  end
  post('rename', root .. '/' .. newname, b)
end

--- d -- create a new directory in the listing's root.
function M.mkdir()
  local buf = target_buf()
  local root = buf and listing_root(buf)
  if not root then
    return notify('not a directory listing')
  end

  local name = prompt('New directory')
  if not name or not validate_name(name) then
    return
  end

  local target = root .. '/' .. name
  local ok, err = vim.uv.fs_mkdir(target, 493) -- 0755
  if not ok then
    return notify('mkdir failed: ' .. tostring(err))
  end
  post('mkdir', target, buf)
end

--- % -- create a new file in the listing's root.
function M.newfile()
  local buf = target_buf()
  local root = buf and listing_root(buf)
  if not root then
    return notify('not a directory listing')
  end

  local name = prompt('New file')
  if not name or not validate_name(name) then
    return
  end

  local target = root .. '/' .. name
  local fd, err = vim.uv.fs_open(target, 'wx', 420) -- 0644; fail if it exists
  if not fd then
    -- wx fails on existing files; fall back to opening for append ("touch").
    local fd2 = vim.uv.fs_open(target, 'a', 420)
    if not fd2 then
      return notify('new file failed: ' .. tostring(err))
    end
    vim.uv.fs_close(fd2)
  else
    vim.uv.fs_close(fd)
  end
  post('newfile', target, buf)
end

--- D -- recursively delete the entry under the cursor.
function M.delete()
  local buf = target_buf()
  local path, name, b = require_entry(buf)
  if not path then
    return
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
  post('delete', path, b)
end

----------------------------------------------------------------------------
-- Attach / setup
----------------------------------------------------------------------------

--- Install the buffer-local keymaps on a listing buffer.
---
--- For netrw: `s:NetrwMaps()` runs *after* the `FileType netrw` event and does
--- `nnoremap <buffer> R`, `d`, `D` unconditionally (they are not wrapped in
--- `hasmapto()`), so the maps have to be re-asserted once the listing is
--- shown. nvim.dir installs its own maps during its render pass as well, and
--- `R` there means "reload" -- our mapping takes that slot over.
--- @param buf? integer
function M.attach(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  local kind = listing_kind(buf)
  if not kind then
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

--- Setup: install the autocmds that (re)attach the maps to listing buffers.
--- @param user? table
function M.setup(user)
  opts = vim.tbl_deep_extend('force', vim.deepcopy(defaults), user or {})

  local group = vim.api.nvim_create_augroup('RdSh5', { clear = true })

  local function maybe_attach(buf)
    if listing_kind(buf) then
      M.attach(buf)
    end
  end

  -- FileType is the first chance; netrw/nvim.dir may overwrite the maps later.
  vim.api.nvim_create_autocmd('FileType', {
    group = group,
    pattern = { 'netrw', 'directory' },
    callback = function(ev)
      maybe_attach(ev.buf)
    end,
  })

  -- Re-assert after the listing has been rendered and shown.
  vim.api.nvim_create_autocmd({ 'BufWinEnter', 'BufEnter' }, {
    group = group,
    pattern = '*',
    callback = function(ev)
      maybe_attach(ev.buf)
    end,
  })

  -- nvim.dir renders lazily (async list callback) and installs its own maps
  -- *after* this event: `DirReadPost` fires inside the render, then `M._map`
  -- sets `R -> <Plug>(nvim-dir-reload)` and friends. Defer to the next tick so
  -- our attach wins.
  vim.api.nvim_create_autocmd('User', {
    group = group,
    pattern = 'DirReadPost',
    callback = function(ev)
      local buf = ev.buf or vim.api.nvim_get_current_buf()
      vim.schedule(function()
        maybe_attach(buf)
      end)
    end,
  })

  -- Also attach to listing buffers that already exist (e.g. lazy `setup()`).
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      maybe_attach(buf)
    end
  end
end

return M
