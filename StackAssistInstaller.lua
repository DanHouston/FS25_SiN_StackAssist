-- Registers Stack Assist only on trailer types that have tension belts. The
-- specialization is deliberately not installed on forks/loaders: they remain
-- the manual source of the stack.
StackAssistInstaller = {}
addModEventListener(StackAssistInstaller)

StackAssistInstaller.installed = false

function StackAssistInstaller:install()
    if self.installed or g_specializationManager == nil then return end
    g_specializationManager:addSpecialization("stackAssist", "StackAssist", Utils.getFilename("scripts/StackAssist.lua", g_currentModDirectory), "")
    self.installed = true
end

function StackAssistInstaller:injectTrailerSpecialization()
    if g_vehicleTypeManager == nil or g_vehicleTypeManager.types == nil then return end
    for typeName, vehicleType in pairs(g_vehicleTypeManager.types) do
        local specs = vehicleType.specializations
        if specs ~= nil
            and SpecializationUtil.hasSpecialization(Trailer, specs)
            and SpecializationUtil.hasSpecialization(TensionBelts, specs)
            and not SpecializationUtil.hasSpecialization(StackAssist, specs) then
            g_vehicleTypeManager:addSpecialization(typeName, StackAssist.name .. ".stackAssist")
        end
    end
end

function StackAssistInstaller:loadMap()
    self:install()
    self:injectTrailerSpecialization()
end

function StackAssistInstaller:deleteMap()
    -- Specializations belong to the game session, not an individual savegame.
    StackAssist.activeTrailer = nil
    StackAssist.nextTargetCheckTime = nil
    StackAssist.instances = {}
end

TypeManager.validateTypes = Utils.appendedFunction(TypeManager.validateTypes, function(self)
    if self.typeName == "vehicle" then
        StackAssistInstaller:install()
        StackAssistInstaller:injectTrailerSpecialization()
    end
end)

StackAssistInstaller:install()
