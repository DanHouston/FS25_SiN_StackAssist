-- Side-only, implement-fed stack transfer for tension-belt trailers.
StackAssist = StackAssist or {}
StackAssist.name = g_currentModName
StackAssist.path = g_currentModDirectory
StackAssist.specName = "spec_stackAssist"
StackAssist.instances = StackAssist.instances or {}
StackAssist.activeTrailer = StackAssist.activeTrailer or nil

function StackAssist.prerequisitesPresent(specializations)
    return SpecializationUtil.hasSpecialization(Trailer, specializations)
        and SpecializationUtil.hasSpecialization(TensionBelts, specializations)
end

function StackAssist.initSpecialization() end

function StackAssist.registerFunctions(vehicleType)
    SpecializationUtil.registerFunction(vehicleType, "stackAssistTransfer", StackAssist.requestTransfer)
end

function StackAssist.registerEventListeners(vehicleType)
    SpecializationUtil.registerEventListener(vehicleType, "onLoad", StackAssist)
    SpecializationUtil.registerEventListener(vehicleType, "onDelete", StackAssist)
    SpecializationUtil.registerEventListener(vehicleType, "onUpdate", StackAssist)
    SpecializationUtil.registerEventListener(vehicleType, "onRegisterActionEvents", StackAssist)
end

function StackAssist.onLoad(self)
    self.spec_stackAssist = { actionEvents = {}, enabled = StackAssist.config.enabledByDefault, lastTransferTime = 0, nextAutoCheckTime = 0, transferredObjects = {}, transferredNodes = {}, autoBlockedSource = nil, slotAssignments = {}, volume = StackAssist.volume.create(self) }
    StackAssist.instances[self] = true
end

function StackAssist.onDelete(self)
    StackAssist.instances[self] = nil
    if StackAssist.activeTrailer == self then StackAssist.activeTrailer = nil end
end

-- Shop-config vehicles are updated every frame even while the shop GUI owns
-- the camera; drawing here keeps the preview visible in that camera mode.
function StackAssist.onUpdate(self, dt, isActiveForInput)
    if self.isClient and self.propertyState == VehiclePropertyState.SHOP_CONFIG then
        StackAssist.volume.draw(StackAssist.volume.ensure(self))
        return
    end
    local spec = self.spec_stackAssist
    -- Remember the trailer selected from the towing vehicle. That target stays
    -- armed while the player changes into a forklift to approach its side.
    if self.isClient and isActiveForInput then StackAssist.activeTrailer = self end
    if self.isClient and not isActiveForInput then StackAssist.updateTarget() end
    local isTargetTrailer = self.isClient and StackAssist.activeTrailer == self
    if self.isClient and StackAssist.config.debugMode and isTargetTrailer then
        local volume = StackAssist.volume.ensure(self)
        StackAssist.volume.draw(volume)
        StackAssist.volume.drawSideDetectionZones(volume)
    end
    if not self.isClient or spec == nil or not spec.enabled or not isTargetTrailer then return end
    local now = g_time or 0
    if now < (spec.nextAutoCheckTime or 0) then return end
    spec.nextAutoCheckTime = now + StackAssist.config.autoCheckIntervalMs
    local source = StackAssist.getPlayerSourceVehicle()
    local detectedItems = nil
    if spec.autoBlockedSource ~= nil then
        if source == spec.autoBlockedSource and StackAssist.util.isVehicleBesideTrailer(self, source) then
            -- Stay blocked for the just-transferred group, but re-arm as soon
            -- as the forklift has picked up a different mounted stack.
            detectedItems = source ~= nil and StackAssist.detection.collectImplementStack(self, source) or {}
            if #detectedItems == 0 then return end
        end
        spec.autoBlockedSource = nil
    end
    local items = detectedItems or (source ~= nil and StackAssist.detection.collectImplementStack(self, source) or {})
    if source ~= nil and source ~= self and #items > 0 then
        if StackAssist.isAutoStackReady(self, items) then StackAssist.requestTransfer(self, source) end

    end
end

-- Keep the current target while cargo is beside it, then acquire the next
-- trailer approached. A disabled current target stays disabled at its side.
function StackAssist.updateTarget()
    local now = g_time or 0
    if now < (StackAssist.nextTargetCheckTime or 0) then return end
    StackAssist.nextTargetCheckTime = now + StackAssist.config.autoCheckIntervalMs
    local source = StackAssist.getPlayerSourceVehicle()
    if source == nil then return end
    local current = StackAssist.activeTrailer
    if current ~= nil and StackAssist.instances[current] and current ~= source
        and StackAssist.volume.ensure(current) ~= nil
        and #StackAssist.detection.collectImplementStack(current, source) > 0 then return end
    local target = nil
    local ambiguous = false
    for trailer in pairs(StackAssist.instances) do
        local spec = trailer.spec_stackAssist
        if trailer ~= source and trailer.propertyState ~= VehiclePropertyState.SHOP_CONFIG
            and spec ~= nil and spec.enabled and StackAssist.isTrailerReady(trailer)
            and StackAssist.volume.ensure(trailer) ~= nil then
            local items = StackAssist.detection.collectImplementStack(trailer, source)
            if #items > 0 then
                -- Do not guess between overlapping loading zones.
                if target ~= nil then ambiguous = true end
                target = trailer
            end
        end
    end
    if target ~= nil and not ambiguous then
        StackAssist.activeTrailer = target
        StackAssist.debug.print("Automatically selected trailer beside carried stack")
    end
end

function StackAssist.onRegisterActionEvents(self, isActiveForInput)
    if not self.isClient or not isActiveForInput then return end
    local spec = self.spec_stackAssist
    self:clearActionEventsTable(spec.actionEvents)
    local _, eventId = self:addActionEvent(spec.actionEvents, "STACKASSIST_STACK", self,
        StackAssist.actionTransfer, false, true, false, true, nil, nil, true, true)
    local _, toggleEventId = self:addActionEvent(spec.actionEvents, "STACKASSIST_TOGGLE", self,
        StackAssist.actionToggle, false, true, false, true, nil, nil, true, true)
    local _, debugEventId = self:addActionEvent(spec.actionEvents, "STACKASSIST_DEBUG", self,
        StackAssist.actionDebug, false, true, false, true, nil, nil, true, true)
    if eventId ~= nil then
        g_inputBinding:setActionEventText(eventId, g_i18n:getText("input_STACKASSIST_STACK"))
        g_inputBinding:setActionEventTextVisibility(eventId, true)
    end
    if toggleEventId ~= nil then
        g_inputBinding:setActionEventText(toggleEventId, g_i18n:getText("input_STACKASSIST_TOGGLE"))
        g_inputBinding:setActionEventTextVisibility(toggleEventId, true)
    end
    if debugEventId ~= nil then
        g_inputBinding:setActionEventText(debugEventId, g_i18n:getText("input_STACKASSIST_DEBUG"))
        g_inputBinding:setActionEventTextVisibility(debugEventId, true)
    end
end

function StackAssist.actionTransfer(self)
    local source = StackAssist.getPlayerSourceVehicle()
    if source == nil or source == self then StackAssist.warn("No active implement found"); return end
    StackAssist.requestTransfer(self, source)
end

function StackAssist.actionToggle(self)
    local spec = self.spec_stackAssist
    spec.enabled = not spec.enabled
    StackAssist.warn("Stack Assist " .. (spec.enabled and "enabled" or "disabled"))
end

function StackAssist.actionDebug(self)
    StackAssist.config.debugMode = not StackAssist.config.debugMode
    StackAssist.warn("Stack Assist debug " .. (StackAssist.config.debugMode and "enabled" or "disabled"))
end

function StackAssist.requestTransfer(trailer, source)
    if trailer == nil or source == nil then return false end
    if g_currentMission:getIsServer() then return StackAssist.transfer(trailer, source) end
    g_client:getServerConnection():sendEvent(StackAssistTransferEvent.new(trailer, source))
    return true
end

function StackAssist.getPlayerSourceVehicle()
    -- Player:getCurrentVehicle can resolve to the towing root in an attached
    -- chain. controlledVehicle is the vehicle the player is actually driving
    -- after moving from the truck into a forklift.
    if g_currentMission ~= nil and g_currentMission.controlledVehicle ~= nil then
        return g_currentMission.controlledVehicle
    end
    return g_localPlayer ~= nil and g_localPlayer:getCurrentVehicle() or nil
end

function StackAssist.isAutoStackReady(trailer, items)
    if #items == 0 then return false end
    if not StackAssist.config.requireLiftBeforeAutoLoad then return true end
    local volume = StackAssist.volume.ensure(trailer)
    if volume == nil then return false end
    for _, item in ipairs(items) do
        local bottom = item.bounds ~= nil and item.bounds.minY or item.position.y
        local _, localBottom = worldToLocal(volume.root, item.position.x, bottom, item.position.z)
        local clearance = localBottom - volume.floorY
        if clearance < StackAssist.config.minimumLiftClearance then
            local spec, now = trailer.spec_stackAssist, g_time or 0
            if StackAssist.config.debugMode and now >= (spec.nextLiftDebugTime or 0) then
                spec.nextLiftDebugTime = now + 1500
                local name = trailer.getName ~= nil and trailer:getName() or tostring(trailer)
                StackAssist.debug.print(string.format("Waiting for lift beside %s: pallet clearance %.3f m, required %.3f m", name, clearance, StackAssist.config.minimumLiftClearance))
            end
            return false
        end
    end
    return true
end

function StackAssist.transfer(trailer, source)
    if not StackAssist.isTrailerReady(trailer) then return false end
    local spec, now = trailer.spec_stackAssist, g_time or 0
    if now - (spec.lastTransferTime or 0) < StackAssist.config.transferCooldownMs then return false end
    spec.lastTransferTime = now
    local items = StackAssist.detection.collectImplementStack(trailer, source)
    if #items == 0 then StackAssist.warn("No mounted stack beside this trailer"); return false end
    local placed, reason = StackAssist.placement.placeStack(trailer, items)
    if placed == 0 then StackAssist.warn(reason or "No clear stack position in trailer"); return false end
    for _, item in ipairs(items) do
        spec.transferredObjects[item.object] = true
        local node = StackAssist.util.getRootNode(item.object)
        if node ~= nil then spec.transferredNodes[node] = true end
    end
    spec.autoBlockedSource = source
    spec.nextAutoCheckTime = now + StackAssist.config.autoCheckIntervalMs
    StackAssist.debug.print(string.format("Transferred %d item(s) from implement", placed))
    return true
end

function StackAssist.isTrailerReady(trailer)
    return trailer ~= nil and trailer.spec_stackAssist ~= nil and trailer.spec_tensionBelts ~= nil
        and StackAssist.util.isStationary(trailer)
end

function StackAssist.warn(text)
    if g_currentMission ~= nil and g_currentMission.showBlinkingWarning ~= nil then g_currentMission:showBlinkingWarning(text) end
end
