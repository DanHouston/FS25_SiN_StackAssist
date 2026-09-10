StackAssist = StackAssist or {}
StackAssist.placement = StackAssist.placement or {}

function StackAssist.placement:surfaceRaycastCallback(hitObjectId, x, y, z, distance, nx, ny, nz)
    local state = self.activeSurfaceRaycast
    if state == nil or ny < 0.5 then return end
    local object, node = g_currentMission:getNodeObject(hitObjectId), hitObjectId
    while object == nil and node ~= nil and node ~= 0 do
        node = getParent(node)
        if node ~= nil and node ~= 0 then object = g_currentMission:getNodeObject(node) end
    end
    if hitObjectId == state.trailer.rootNode or object == state.trailer then
        local _, localY = worldToLocal(state.volume.root, x, y, z)
        if localY >= state.volume.floorY - 0.25 and localY <= state.startY then
            state.hitY = localY
        end
    end
end

function StackAssist.placement.getSurfaceHeight(trailer, volume, localX, localZ)
    if raycastClosest == nil then return nil end
    local startY = volume.deckProbeY or math.min(volume.floorY + StackAssist.config.deckProbeClearance, volume.maxY - 0.05)
    local x, y, z = localToWorld(volume.root, localX, startY, localZ)
    local dx, dy, dz = localDirectionToWorld(volume.root, 0, -1, 0)
    StackAssist.placement.activeSurfaceRaycast = { trailer = trailer, volume = volume, startY = startY }
    raycastClosest(x, y, z, dx, dy, dz, startY - volume.floorY + 0.25, "surfaceRaycastCallback", StackAssist.placement, CollisionFlag.VEHICLE)
    local state = StackAssist.placement.activeSurfaceRaycast
    StackAssist.placement.activeSurfaceRaycast = nil
    return state.hitY
end

function StackAssist.placement.getSupportedSurfaceHeight(trailer, volume, localX, localZ, footprint)
    -- A stepped flatbed cannot be treated as one mathematical plane. Probe
    -- the centre and the front/rear support points along its length.  Using
    -- outer X corners also catches raised side rails on flatbeds, which made
    -- valid edge lanes look like a different floor level.
    local halfZ = footprint.z * 0.5
    local halfX = footprint.x * 0.5
    local samples = {
        { 0, 0 },
        { footprint.x > footprint.z and -halfX or 0, footprint.x > footprint.z and 0 or -halfZ },
        { footprint.x > footprint.z and halfX or 0, footprint.x > footprint.z and 0 or halfZ }
    }
    local minY, maxY = math.huge, -math.huge
    for _, sample in ipairs(samples) do
        local y = StackAssist.placement.getSurfaceHeight(trailer, volume, localX + sample[1], localZ + sample[2])
        if y == nil then return nil end
        minY, maxY = math.min(minY, y), math.max(maxY, y)
    end
    if maxY - minY > 0.035 then return nil end
    -- The highest sampled contact is the only safe placement height if a
    -- slightly uneven collision mesh reports a few millimetres of variation.
    return maxY
end

function StackAssist.placement.getFootprint(item, widthAxis)
    local x, z = item.size.x, item.size.z
    local narrow, long = math.min(x, z), math.max(x, z)
    local xIsNarrow = widthAxis == "x"
    return { cross = narrow, along = long, x = xIsNarrow and narrow or long, z = xIsNarrow and long or narrow, rotated = xIsNarrow and x > z or (not xIsNarrow and x < z) }
end

function StackAssist.placement.getCrossLayout(width, itemWidth, gap, allowOverhang)
    local columns = math.floor((width + 0.001) / itemWidth)
    local crossGap = columns > 1 and math.max(0, math.min(gap, (width - columns * itemWidth) / (columns - 1))) or 0
    if allowOverhang and columns >= 1 then
        local fraction = math.max(0, math.min(0.25, StackAssist.config.maxSideOverhangFraction))
        local extraColumns = columns + 1
        local availableGap = (width + 2 * itemWidth * fraction - extraColumns * itemWidth) / (extraColumns - 1)
        if availableGap >= -0.000001 then
            columns, crossGap = extraColumns, math.max(0, math.min(gap, availableGap))
        end
    end
    local span = columns * itemWidth + math.max(0, columns - 1) * crossGap
    return columns, crossGap, span
end

function StackAssist.placement.createPlan(trailer, items)
    local volume = StackAssist.volume.ensure(trailer)
    if volume == nil or #items == 0 then return nil, "Trailer has no valid stacking volume" end
    -- Keep detection geometry in the carried orientation. Only the placement
    -- copy uses the flat-end dimensions: diameter across, bale width high.
    local placementItems = {}
    for _, item in ipairs(items) do
        local copy = {}
        for key, value in pairs(item) do copy[key] = value end
        if item.object.isRoundbale == true then
            local diameter, width = item.object.diameter, item.object.width
            if type(diameter) ~= "number" or type(width) ~= "number" or diameter <= 0 or width <= 0 then
                return nil, "Round bale has no valid diameter or width"
            end
            copy.size = { x = diameter, y = width, z = diameter }
            copy.roundBaleUpright = true
        end
        table.insert(placementItems, copy)
    end
    items = placementItems
    local layout = StackAssist.util.getTrailerLayout(trailer, volume)
    local first, firstFootprint, gap = items[1].size, StackAssist.placement.getFootprint(items[1], layout.widthAxis), StackAssist.config.placementGap
    local width = layout.widthAxis == "x" and volume.maxX - volume.minX or volume.maxZ - volume.minZ
    local length = layout.lengthAxis == "x" and volume.maxX - volume.minX or volume.maxZ - volume.minZ
    -- Width is a hard physical limit.  Count the pallet footprints first and
    -- only add separation when the particular deck has room for it.  This
    -- preserves exact fits (such as 3 x 0.90 m on a 2.70 m flatbed).
    local columns = math.floor((width + 0.001) / firstFootprint.cross)
    local rows = math.floor((length + gap) / (firstFootprint.along + gap))
    if columns < 1 or rows < 1 then return nil, "Stack is too large for this trailer" end
    local crossGap = columns > 1 and math.max(0, math.min(gap, (width - columns * firstFootprint.cross) / (columns - 1))) or 0

    local moving = {}
    for _, item in ipairs(items) do moving[item.object] = true end
    local existing = StackAssist.detection.collectCargoInVolume(trailer, moving)
    -- Physics settles a pallet by a few millimetres after every transfer.
    -- Preserve the grid coordinates that Stack Assist assigned instead of
    -- letting that harmless drift change the next row/lane decision.
    local assignments = trailer.spec_stackAssist.slotAssignments or {}
    for _, cargo in ipairs(existing) do
        local assigned = assignments[cargo.object]
        if assigned ~= nil then
            cargo.position, cargo.size = assigned.position, assigned.size
        end
    end
    if StackAssist.config.debugMode and #existing > 0 then
        local trace = {}
        for index, cargo in ipairs(existing) do
            if index > 6 then break end
            local name = cargo.object.getName ~= nil and cargo.object:getName() or cargo.object.typeName or "unknown"
            table.insert(trace, string.format("%s@(%.2f,%.2f)", tostring(name), cargo.position.x, cargo.position.z))
        end
        StackAssist.debug.print(string.format("Packing occupancy: %d existing stackable item(s): %s", #existing, table.concat(trace, " ")))
    end
    StackAssist.debug.print(string.format("Packing plan: %d across x %d rows (deck %.2f x %.2f m; pallet %.2f across x %.2f along; cross gap %.3f m; width=%s/%s; front sign %d)", columns, rows, width, length, firstFootprint.cross, firstFootprint.along, crossGap, layout.widthAxis, volume.widthSource or volume.source, layout.frontSign))
    -- Determine deck support once per longitudinal row, at the centreline.
    -- The trailer step runs across the deck, so its height belongs to the
    -- whole row—not to individual pallet lanes.  This prevents collision
    -- details near a rail from making a clean three-wide row appear random.
    local hasTrackedCargo = false
    for _, cargo in ipairs(existing) do
        if assignments[cargo.object] ~= nil then hasTrackedCargo = true; break end
    end
    local slots = hasTrackedCargo and trailer.spec_stackAssist.gridSlots or nil
    if slots == nil then
        local allowOverhang, reason = false, "existing cargo retains original width"
        -- A wider layout is chosen only for an empty deck. Existing cargo
        -- keeps the previous coordinates, including after a save reload.
        if #existing == 0 then allowOverhang, reason = StackAssist.volume.isOpenDeck(trailer, volume, layout) end
        local span
        columns, crossGap, span = StackAssist.placement.getCrossLayout(width, firstFootprint.cross, gap, allowOverhang)
        local crossStart = (layout.widthAxis == "x" and volume.minX or volume.minZ)
        if span > width then crossStart = crossStart + (width - span) * 0.5 end
        StackAssist.debug.print(string.format("Overhang layout: %d across, %.3f m per side; %s", columns, math.max(0, (span - width) * 0.5), reason))
        local rowSurfaces, rowAlong = {}, {}
        local crossCenter = (layout.widthAxis == "x" and volume.minX + volume.maxX or volume.minZ + volume.maxZ) * 0.5
        local lengthMin, lengthMax = layout.lengthAxis == "x" and volume.minX or volume.minZ, layout.lengthAxis == "x" and volume.maxX or volume.maxZ
        local along = layout.frontSign > 0 and lengthMax - firstFootprint.along * 0.5 or lengthMin + firstFootprint.along * 0.5
        local row = 0
        -- Search across unsupported step crossings in centimetre increments.
        -- Every accepted row is probed at its final position before caching.
        while along - firstFootprint.along * 0.5 >= lengthMin - 0.001
            and along + firstFootprint.along * 0.5 <= lengthMax + 0.001 do
            local centreX, centreZ = layout.widthAxis == "x" and crossCenter or along, layout.widthAxis == "x" and along or crossCenter
            local surface = StackAssist.placement.getSupportedSurfaceHeight(trailer, volume, centreX, centreZ, firstFootprint)
            if surface ~= nil then
                rowAlong[row], rowSurfaces[row] = along, surface
                row = row + 1
                along = along - layout.frontSign * (firstFootprint.along + gap)
            else
                along = along - layout.frontSign * 0.01
            end
        end
        rows = row
        if StackAssist.config.debugMode then
            local trace = {}
            for index = 0, rows - 1 do
                table.insert(trace, string.format("%.2f:%.2f", rowAlong[index], rowSurfaces[index]))
            end
            StackAssist.debug.print(string.format("Deck probe %.2f; ceiling %.2f; supported rows along:height %s",
                volume.deckProbeY or volume.floorY + StackAssist.config.deckProbeClearance, volume.maxY, table.concat(trace, " ")))
        end
        -- Keep each row at the coordinates where its support was measured.
        -- Moving a row after probing can put it across the step or outside the deck.
        slots = {}
        local maxLayers = math.floor((volume.maxY - volume.floorY + gap) / (first.y + gap))
        for layer = 0, maxLayers - 1 do
            for row = 0, rows - 1 do
                local surfaceY = rowSurfaces[row]
                if surfaceY ~= nil then
                    for column = 0, columns - 1 do
                        local cross = crossStart + firstFootprint.cross * 0.5 + column * (firstFootprint.cross + crossGap)
                        local along = rowAlong[row]
                        local x, z = layout.widthAxis == "x" and cross or along, layout.widthAxis == "x" and along or cross
                        table.insert(slots, {
                            x = x,
                            y = surfaceY + first.y * 0.5 + layer * (first.y + gap),
                            z = z,
                            layer = layer,
                            maxY = volume.maxY
                        })
                    end
                end
            end
        end
        StackAssist.debug.print(string.format("Built fixed grid: %d supported rows, %d slots", rows, #slots))
        trailer.spec_stackAssist.gridSlots = slots
    end
    -- Stack Assist owns a real grid, not a reconstruction from physics
    -- positions. Every successful placement claims one numbered cell; future
    -- transfers always take the next free cell in grid order.
    local spec, assignments = trailer.spec_stackAssist, trailer.spec_stackAssist.slotAssignments or {}
    local present, occupied, external, trackedCount = {}, {}, {}, 0
    for _, cargo in ipairs(existing) do
        present[cargo.object] = true
        local assigned = assignments[cargo.object]
        if assigned ~= nil and assigned.slotIndex ~= nil then
            occupied[assigned.slotIndex] = true
            trackedCount = trackedCount + 1
        else
            table.insert(external, cargo)
        end
    end
    for object, _ in pairs(assignments) do
        if not present[object] then assignments[object] = nil end
    end
    local gridSize = spec.gridSize
    if trackedCount > 0 and gridSize ~= nil
        and (math.abs(gridSize.cross - firstFootprint.cross) > 0.01 or math.abs(gridSize.along - firstFootprint.along) > 0.01 or math.abs(gridSize.height - first.y) > 0.01) then
        return nil, "Pallet size differs from the active trailer grid"
    end
    if trackedCount == 0 then
        spec.gridSize = { cross = firstFootprint.cross, along = firstFootprint.along, height = first.y }
    end
    local function externalBlocks(slot, item)
        local candidateSize = StackAssist.placement.getFootprint(item, layout.widthAxis)
        for _, used in ipairs(external) do
            if math.abs(slot.x - used.position.x) < (candidateSize.x + used.size.x) * 0.5 + gap
                and math.abs(slot.y - used.position.y) < (item.size.y + used.size.y) * 0.5 + gap
                and math.abs(slot.z - used.position.z) < (candidateSize.z + used.size.z) * 0.5 + gap then return true end
        end
        return false
    end

    local plan, nextSlot = {}, 1
    local rejectedOccupied, rejectedHeight, rejectedExternal = 0, 0, 0
    for _, item in ipairs(items) do
        local footprint = StackAssist.placement.getFootprint(item, layout.widthAxis)
        if math.abs(footprint.cross - firstFootprint.cross) > 0.01 or math.abs(footprint.along - firstFootprint.along) > 0.01 or math.abs(item.size.y - first.y) > 0.01 then
            return nil, "Implement stack contains different pallet sizes"
        end
        local slot, slotIndex = nil, nil
        while nextSlot <= #slots and slot == nil do
            local candidate = slots[nextSlot]
            local candidateIndex = nextSlot
            nextSlot = nextSlot + 1
            local heightFits = candidate.y + item.size.y * 0.5 <= volume.maxY + 0.001
            local blockedExternally = externalBlocks(candidate, item)
            if not occupied[candidateIndex] and heightFits and not blockedExternally then
                slot, slotIndex = candidate, candidateIndex
                occupied[candidateIndex] = true
            else
                if occupied[candidateIndex] then rejectedOccupied = rejectedOccupied + 1 end
                if not heightFits then rejectedHeight = rejectedHeight + 1 end
                if blockedExternally then rejectedExternal = rejectedExternal + 1 end
            end
        end
        if slot == nil then
            StackAssist.debug.print(string.format("No slot: %d total, %d occupied, %d over height, %d blocked by untracked cargo", #slots, rejectedOccupied, rejectedHeight, rejectedExternal))
            if rejectedOccupied >= #slots then return nil, "Trailer grid is full" end
            if rejectedExternal > 0 then return nil, string.format("Trailer slots blocked by %d untracked cargo overlap(s)", rejectedExternal) end
            if rejectedHeight > 0 then return nil, "No vertical room remains above the trailer deck" end
            return nil, "No clear position remains inside the trailer stacking volume"
        end
        local x, y, z = localToWorld(volume.root, slot.x, slot.y, slot.z)
        local rx, ry, rz = getWorldRotation(volume.root)
        if item.roundBaleUpright then
            -- Round-bale mesh depth becomes vertical when standing on an end.
            -- Rotate about X to exchange Y/Z; width metadata is not a mesh axis.
            rx, ry, rz = localRotationToWorld(volume.root, math.pi * 0.5, 0, 0)
            StackAssist.debug.print(string.format("Round bale flat-end placement: X rotation 90 deg, diameter %.2f m, height %.2f m", item.size.x, item.size.y))
        elseif footprint.rotated then
            rx, ry, rz = localRotationToWorld(volume.root, 0, math.pi * 0.5, 0)
        end
        table.insert(plan, { item = item, slot = slot, slotIndex = slotIndex, size = { x = footprint.x, y = item.size.y, z = footprint.z }, position = { x = x, y = y, z = z, rx = rx, ry = ry, rz = rz } })
    end
    if StackAssist.config.debugMode then
        local trace = {}
        for index, entry in ipairs(plan) do
            if index > 6 then break end
            table.insert(trace, string.format("%d:(%.2f,%.2f,%.2f)", index, entry.slot.x, entry.slot.y, entry.slot.z))
        end
        StackAssist.debug.print("Placement slots local x,y,z: " .. table.concat(trace, " "))
    end
    return plan
end

function StackAssist.placement.moveObject(object, position, deferPhysics)
    local node = StackAssist.util.getRootNode(object)
    if node == nil then return false end
    -- Scene transforms do not move an active rigid body. Remove the body
    -- first, then release its fork mount, move it, and finally restore physics.
    if object.removeFromPhysics ~= nil then
        object:removeFromPhysics()
    elseif removeFromPhysics ~= nil then
        removeFromPhysics(node)
    end
    StackAssist.util.unmount(object)
    link(getRootNode(), node)
    setWorldTranslation(node, position.x, position.y, position.z)
    if position.rx ~= nil then setWorldRotation(node, position.rx, position.ry, position.rz) end
    if setLinearVelocity ~= nil then setLinearVelocity(node, 0, 0, 0) end
    if setAngularVelocity ~= nil then setAngularVelocity(node, 0, 0, 0) end
    if deferPhysics then return true end
    StackAssist.placement.restorePhysics(object, node)
    return true
end

function StackAssist.placement.restorePhysics(object, node)
    if object.addToPhysics ~= nil then
        object:addToPhysics()
    elseif addToPhysics ~= nil then
        addToPhysics(node)
    end
    if setLinearVelocity ~= nil then setLinearVelocity(node, 0, 0, 0) end
    if setAngularVelocity ~= nil then setAngularVelocity(node, 0, 0, 0) end
    if object.networkTimeInterpolator ~= nil then object.networkTimeInterpolator:reset() end
    if object.raiseActive ~= nil then object:raiseActive() end
end

function StackAssist.placement.placeStack(trailer, items)
    local plan, reason = StackAssist.placement.createPlan(trailer, items)
    if plan == nil then return 0, reason end
    local placed, prepared = 0, {}
    for _, entry in ipairs(plan) do
        if StackAssist.placement.moveObject(entry.item.object, entry.position, true) then
            placed = placed + 1
            table.insert(prepared, { object = entry.item.object, node = StackAssist.util.getRootNode(entry.item.object) })
            trailer.spec_stackAssist.slotAssignments[entry.item.object] = { slotIndex = entry.slotIndex, position = entry.slot, size = entry.size }
        end
    end
    -- Restore bodies only after every pallet has been snapped to the same
    -- trailer coordinate system; this prevents sequential collision kicks.
    for _, entry in ipairs(prepared) do
        if entry.node ~= nil then StackAssist.placement.restorePhysics(entry.object, entry.node) end
    end
    return placed
end
