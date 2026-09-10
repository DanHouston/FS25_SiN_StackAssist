StackAssist = StackAssist or {}
StackAssist.detection = StackAssist.detection or {}

function StackAssist.detection:overlapCallback(nodeId)
    local scan = self.activeScan
    if scan == nil or nodeId == nil or nodeId == 0 then return true end
    local object, node = g_currentMission:getNodeObject(nodeId), nodeId
    while object == nil and node ~= nil and node ~= 0 do
        node = getParent(node)
        if node ~= nil and node ~= 0 then object = g_currentMission:getNodeObject(node) end
    end
    if object ~= nil and object ~= scan.trailer and not scan.seen[object] then
        scan.seen[object] = true
        table.insert(scan.objects, object)
    end
    return true
end

function StackAssist.detection.collectSideObjects(trailer)
    local objects, seen = StackAssist.util.getMissionObjects(), {}
    for _, object in ipairs(objects) do seen[object] = true end
    local volume = StackAssist.volume.ensure(trailer)
    if volume == nil or overlapBox == nil then return objects end
    local cx, cy, cz = localToWorld(volume.root, (volume.minX + volume.maxX) * 0.5, (volume.floorY + volume.maxY) * 0.5, (volume.minZ + volume.maxZ) * 0.5)
    local rx, ry, rz = getWorldRotation(volume.root)
    StackAssist.detection.activeScan = { trailer = trailer, objects = objects, seen = seen }
    local mask = CollisionFlag.DYNAMIC_OBJECT + CollisionFlag.VEHICLE
    overlapBox(cx, cy, cz, rx, ry, rz,
        (volume.maxX - volume.minX) * 0.5 + StackAssist.config.sideReach,
        (volume.maxY - volume.floorY) * 0.5 + 2.5,
        (volume.maxZ - volume.minZ) * 0.5 + StackAssist.config.sideTolerance,
        "overlapCallback", StackAssist.detection, mask, true, true, true, true)
    objects = StackAssist.detection.activeScan.objects
    StackAssist.detection.activeScan = nil
    return objects
end

function StackAssist.detection.collectCargoInVolume(trailer, excluded)
    local volume, cargo = StackAssist.volume.ensure(trailer), {}
    if volume == nil then return cargo end
    for _, object in ipairs(StackAssist.detection.collectSideObjects(trailer)) do
        if object ~= trailer and (excluded == nil or not excluded[object]) and StackAssist.util.isLikelyCargo(object) then
            local position = StackAssist.util.getWorldPosition(object)
            if position ~= nil then
                local p = StackAssist.util.getLocalPosition(volume.root, position)
                if p.x >= volume.minX and p.x <= volume.maxX and p.y >= volume.floorY - 0.1 and p.y <= volume.maxY + 0.1 and p.z >= volume.minZ and p.z <= volume.maxZ then
                    local size = StackAssist.util.getDimensions(object)
                    table.insert(cargo, { object = object, position = p, size = { x = math.min(size.x, size.z), y = size.y, z = math.max(size.x, size.z) } })
                end
            end
        end
    end
    return cargo
end

function StackAssist.detection.collectImplementStack(trailer, source)
    local vehicles, all = StackAssist.util.getConnectedVehicles(source, trailer), StackAssist.detection.collectSideObjects(trailer)
    local mountedSeeds, groupAtSide = {}, false
    local trailerSpec = trailer.spec_stackAssist
    local transferred, transferredNodes = trailerSpec.transferredObjects or {}, trailerSpec.transferredNodes or {}
    local mountedCount, proximityCount = 0, 0
    for _, object in ipairs(all) do
        local node = StackAssist.util.getRootNode(object)
        local alreadyTransferred = transferred[object] or (node ~= nil and transferredNodes[node])
        local mounted = not alreadyTransferred and not StackAssist.util.isVehicleObject(object) and StackAssist.util.isMountedTo(object, vehicles)
        local nearImplement = not alreadyTransferred and not mounted and StackAssist.util.isLikelyCargo(object) and StackAssist.util.isNearVehicleChain(object, vehicles)
        if mounted then mountedCount = mountedCount + 1 end
        if nearImplement then proximityCount = proximityCount + 1 end
        if object ~= trailer and mounted then
            if StackAssist.util.isSideOfTrailer(trailer, object) then groupAtSide = true end
            local bounds = StackAssist.util.getCargoBounds(object)
            if bounds ~= nil then
                local rootPosition = StackAssist.util.getWorldPosition(object)
                local entry = { object = object, position = bounds.position, size = bounds.size, bounds = bounds, rootY = rootPosition and rootPosition.y or bounds.position.y }
                table.insert(mountedSeeds, entry)
            end
        end
    end
    -- Side proximity is retained for diagnostics only. Stack Assist never
    -- picks up loose ground cargo; a source must be mounted to the implement.
    -- Trigger on the carried group, not each pallet centre independently.
    -- Inner pallets may already be over the deck while the outer ones enter.
    local seeds = groupAtSide and mountedSeeds or {}
    local items, added = {}, {}
    for _, seed in ipairs(seeds) do
        if not added[seed.object] then
            table.insert(items, seed); added[seed.object] = true
            local currentRootY = seed.rootY
            while #items < StackAssist.config.maxStackItems do
                local nextItem, nextRootY = nil, math.huge
                for _, object in ipairs(all) do
                    local node = StackAssist.util.getRootNode(object)
                    if not added[object] and not transferred[object] and not (node ~= nil and transferredNodes[node]) and object ~= trailer
                        and StackAssist.util.isLikelyCargo(object) and StackAssist.util.isSideOfTrailer(trailer, object) then
                        local bounds = StackAssist.util.getCargoBounds(object)
                        if bounds ~= nil then
                            local p, s = bounds.position, bounds.size
                            local rootPosition = StackAssist.util.getWorldPosition(object)
                            local rootY = rootPosition and rootPosition.y or p.y
                            local maxDx = math.max(0.1, (seed.size.x + s.x) * 0.5 - StackAssist.config.stackMinimumOverlap)
                            local maxDz = math.max(0.1, (seed.size.z + s.z) * 0.5 - StackAssist.config.stackMinimumOverlap)
                            local rise = rootY - currentRootY
                            if math.abs(p.x - seed.position.x) <= maxDx and math.abs(p.z - seed.position.z) <= maxDz
                                and rise >= StackAssist.config.stackMinimumRise
                                and rise <= math.max(seed.size.y, s.y) + StackAssist.config.stackVerticalTolerance
                                and rootY < nextRootY then
                                nextItem, nextRootY = { object = object, position = p, size = s, bounds = bounds, rootY = rootY }, rootY
                            end
                        end
                    end
                end
                if nextItem == nil then break end
                table.insert(items, nextItem); added[nextItem.object] = true; currentRootY = nextItem.rootY
            end
        end
    end
    table.sort(items, function(a, b) return a.position.y < b.position.y end)
    if #items > 0 then
        local size = items[1].size
        StackAssist.debug.print(string.format("Found implement stack with %d item(s), footprint %.2f x %.2f m", #items, size.x, size.z))
    end
    StackAssist.detection.reportScan(trailer, source, #all, mountedCount, proximityCount, #seeds, #items)
    return items
end

function StackAssist.detection.reportScan(trailer, source, scanned, mounted, proximity, seeds, stacked)
    if not StackAssist.config.debugMode then return end
    local spec, now = trailer.spec_stackAssist, g_time or 0
    if now < (spec.nextDebugScanTime or 0) then return end
    spec.nextDebugScanTime = now + 1500
    local sourceName = source.getName ~= nil and source:getName() or tostring(source)
    StackAssist.debug.print(string.format("Side scan (%s): %d bodies, %d mounted, %d near implement, %d source(s), %d stack item(s)", sourceName, scanned, mounted, proximity, seeds, stacked))
end
