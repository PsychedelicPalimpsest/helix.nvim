-- Set package path to include repo
local script_dir = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
package.path = script_dir .. "/?.lua;" .. script_dir .. "/lua/?.lua;" .. script_dir .. "/lua/?/init.lua;" .. package.path

local H = require("tests.harness")

require("tests.test_core")
require("tests.test_motions")
require("tests.test_multicursor_and_operators")
require("tests.test_advanced_features")
require("tests.test_regressions")

local success = H.summary()
if not success then
  vim.cmd("cquit 1")
else
  vim.cmd("qall!")
end
