" Minimal init for running the headless tests:
"   nvim --headless --clean -u tests/minimal.vim \
"     -c 'lua require("tests.rdsh5_spec").run()' -c 'qa!'
"
" SPDX-License-Identifier: GPL-3.0-or-later
" Copyright (C) 2025 dalmurii
set nocompatible
set rtp+=.

runtime plugin/rdsh5.lua
