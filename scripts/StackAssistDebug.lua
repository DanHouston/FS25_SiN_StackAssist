StackAssist = StackAssist or {}
StackAssist.debug = StackAssist.debug or {}

function StackAssist.debug.print(message)
    if StackAssist.config ~= nil and StackAssist.config.debugMode then print("[StackAssist] " .. tostring(message)) end
end
