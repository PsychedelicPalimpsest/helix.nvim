local M = {}

local total = 0
local passed = 0
local failed = 0
local errors = {}

function M.describe(name, fn)
  print("\n\27[1;34m=== " .. name .. " ===\27[0m")
  fn()
end

function M.it(name, fn)
  total = total + 1
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("  \27[32m✔\27[0m " .. name)
  else
    failed = failed + 1
    print("  \27[31m✖\27[0m " .. name)
    print("    \27[31mError:\27[0m " .. tostring(err))
    table.insert(errors, { name = name, err = err })
  end
end

function M.assert_eq(actual, expected, msg)
  if vim.deep_equal(actual, expected) then
    return
  end
  local act_str = vim.inspect(actual)
  local exp_str = vim.inspect(expected)
  local extra = msg and (" (" .. msg .. ")") or ""
  error(string.format("Assertion failed%s:\nExpected: %s\nActual:   %s", extra, exp_str, act_str), 2)
end

function M.assert_true(cond, msg)
  if not cond then
    error(string.format("Expected true, got false%s", msg and (" (" .. msg .. ")") or ""), 2)
  end
end

function M.summary()
  print("\n" .. string.rep("=", 50))
  print(string.format("Test Summary: \27[32m%d passed\27[0m, \27[31m%d failed\27[0m, %d total", passed, failed, total))
  print(string.rep("=", 50))
  if failed > 0 then
    print("\n\27[31mFailed Tests:\27[0m")
    for _, item in ipairs(errors) do
      print("  ✖ " .. item.name .. ": " .. tostring(item.err))
    end
    return false
  end
  return true
end

return M
