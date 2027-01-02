-- Dermo Chat: boot entry. Runs after all modules are registered by the builder.
local Util = require("util")

local existing = Util.env.DermoApp
if type(existing) == "table" and existing.running and existing.root and existing.root.Parent then
    pcall(function()
        if existing.setPanelVisible then
            existing:setPanelVisible(true)
        end
    end)
    print("[Dermo] Chat is already running")
    return
end

local App = require("app")
App.new()
