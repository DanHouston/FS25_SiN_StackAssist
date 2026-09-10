-- Read-only stacking volume. Tension-belt anchor pairs define the usable
-- horizontal envelope, which is more reliable than a vehicle's visual bounds.
StackAssist = StackAssist or {}
StackAssist.volume = StackAssist.volume or {}

local function addPoint(volume, x, y, z)
    volume.minX = math.min(volume.minX, x); volume.maxX = math.max(volume.maxX, x)
    volume.minY = math.min(volume.minY, y); volume.maxY = math.max(volume.maxY, y)
    volume.minZ = math.min(volume.minZ, z); volume.maxZ = math.max(volume.maxZ, z)
end

function StackAssist.volume.create(trailer)
    local belts = trailer.spec_tensionBelts
    local root = trailer.rootNode
    if root == nil or belts == nil or belts.hasTensionBelts ~= true or #(belts.sortedBelts or {}) < 2 then return nil end
    local volume = { root = root, minX = math.huge, minY = math.huge, minZ = math.huge, maxX = -math.huge, maxY = -math.huge, maxZ = -math.huge }
    for _, belt in ipairs(belts.sortedBelts) do
        if belt.startNode ~= nil and belt.endNode ~= nil then
            local sx, sy, sz = localToLocal(belt.startNode, root, 0, 0, 0)
            local ex, ey, ez = localToLocal(belt.endNode, root, 0, 0, 0)
            addPoint(volume, sx, sy, sz); addPoint(volume, ex, ey, ez)
        end
    end
    if volume.minX == math.huge or volume.maxX - volume.minX < 0.25 or volume.maxZ - volume.minZ < 0.25 then return nil end
    local inset = StackAssist.config.volumeInset
    volume.minX, volume.maxX = volume.minX + inset, volume.maxX - inset
    volume.minZ, volume.maxZ = volume.minZ + inset, volume.maxZ - inset
    -- Belt anchors are deliberately set inboard on many flatbeds.  They are
    -- excellent for finding the deck length and floor, but using their span as
    -- the deck width can throw away a complete pallet lane.  FS exposes the
    -- vehicle's declared width/offset for exactly this purpose (and UAL uses
    -- the same metadata for its load volume).  Only widen the cross-deck X
    -- bounds; the belt anchors remain authoritative for the ends of the deck.
    local size = trailer.size or {}
    local declaredWidth = size.width or trailer.sizeWidth
    if declaredWidth ~= nil and declaredWidth > volume.maxX - volume.minX then
        local widthOffset = size.widthOffset or 0
        -- Do not inset the declared cross-deck width.  Some standard decks
        -- are exactly three pallet widths wide; consuming even a few
        -- millimetres incorrectly turns those into a two-column load.
        volume.minX = widthOffset - declaredWidth * 0.5
        volume.maxX = widthOffset + declaredWidth * 0.5
        volume.widthSource = "vehicleSize"
    else
        volume.widthSource = "tensionBelts"
    end
    volume.floorY = volume.minY
    volume.maxY = volume.floorY + math.max(belts.defaultHeight or 0, StackAssist.config.minimumVolumeHeight)
    -- Some stepped flatbeds expose all belt anchors at the lower deck.
    -- Anchors can also sit below the lower collision deck. Allow enough
    -- clearance for both that offset and the raised section, while
    -- keeping the probe inside the loading volume rather than above a roof.
    volume.deckProbeY = math.min(volume.floorY + StackAssist.config.deckProbeClearance, volume.maxY - 0.05)
    volume.source = "tensionBelts"
    return volume
end

function StackAssist.volume.ensure(trailer)
    local spec = trailer.spec_stackAssist
    if spec ~= nil and spec.volume == nil then spec.volume = StackAssist.volume.create(trailer) end
    return spec and spec.volume or nil
end

function StackAssist.volume:obstructionCallback(hitNode, x, y, z)
    local scan = self.obstructionScan
    if scan == nil then return true end
    local node, owner = hitNode, nil
    while node ~= nil and node ~= 0 do
        if node == scan.trailer.rootNode then owner = scan.trailer; break end
        owner = g_currentMission:getNodeObject(node)
        if owner ~= nil then break end
        node = getParent(node)
    end
    -- Cargo, forks and neighbouring vehicles do not define trailer structure.
    -- Continue the ray so they cannot hide an actual wall behind them.
    if owner ~= nil and owner ~= scan.trailer then return true end
    scan.blocked = true
    local lx, ly, lz = worldToLocal(scan.volume.root, x, y, z)
    scan.detail = string.format("%s node %s at local %.2f,%.2f,%.2f",
        owner == scan.trailer and "trailer" or "unresolved", tostring(hitNode), lx, ly, lz)
    return true
end

function StackAssist.volume.isOpenDeck(trailer, volume, layout)
    local filename = string.lower((trailer.configFileName or ""):gsub("\\", "/"))
    local override = StackAssist.config.openDeckOverrides[filename]
    if override == false then return false, "disabled by trailer override" end
    if override ~= true then
        -- Do not infer openness merely from an open curtain or absent hits.
        local cover = trailer.spec_cover
        if cover ~= nil and (cover.hasCovers == true or next(cover.covers or {}) ~= nil) then
            return false, "configured cover (open or closed)"
        end
        local item = g_storeManager ~= nil and g_storeManager:getItemByXMLFilename(trailer.configFileName) or nil
        local category = item ~= nil and string.upper(item.categoryName or "") or ""
        if not StackAssist.config.openDeckCategories[category] then
            return false, "unknown/enclosed category: " .. category
        end
    end
    if raycastAll == nil then return false, "collision queries unavailable" end
    local crossMin = layout.widthAxis == "x" and volume.minX or volume.minZ
    local crossMax = layout.widthAxis == "x" and volume.maxX or volume.maxZ
    local alongMin = layout.lengthAxis == "x" and volume.minX or volume.minZ
    local alongMax = layout.lengthAxis == "x" and volume.maxX or volume.maxZ
    local cross = (crossMin + crossMax) * 0.5
    local function clearRay(x, y, z, dx, dy, dz, distance)
        local wx, wy, wz = localToWorld(volume.root, x, y, z)
        local vx, vy, vz = localDirectionToWorld(volume.root, dx, dy, dz)
        local scan = { blocked = false, trailer = trailer, volume = volume }
        StackAssist.volume.obstructionScan = scan
        raycastAll(wx, wy, wz, vx, vy, vz, distance, "obstructionCallback", StackAssist.volume,
            CollisionFlag.VEHICLE + CollisionFlag.DYNAMIC_OBJECT)
        StackAssist.volume.obstructionScan = nil
        return not scan.blocked, scan.detail
    end
    for _, fraction in ipairs({ 0.15, 0.35, 0.5, 0.65, 0.85 }) do
        local along = alongMin + (alongMax - alongMin) * fraction
        local x, z = layout.widthAxis == "x" and cross or along, layout.widthAxis == "x" and along or cross
        local deck = StackAssist.placement.getSurfaceHeight(trailer, volume, x, z)
        if deck == nil then return false, "deck support unconfirmed" end
        local roofClear, roofDetail = clearRay(x, deck + 0.15, z, 0, 1, 0, math.max(6, volume.maxY - deck + 1))
        if not roofClear then
            return false, "overhead obstruction: " .. roofDetail
        end
        for _, height in ipairs({ 0.15, 0.5, 1.0, 1.5 }) do
            for _, sign in ipairs({ -1, 1 }) do
                local dx, dz = layout.widthAxis == "x" and sign or 0, layout.widthAxis == "x" and 0 or sign
                local sideClear, sideDetail = clearRay(x, deck + height, z, dx, 0, dz, (crossMax - crossMin) * 0.5 + 0.25)
                if not sideClear then
                    return false, "side obstruction: " .. sideDetail
                end
            end
        end
    end
    return true, override == true and "open-deck override and clear probes" or "open-deck category and clear probes"
end

function StackAssist.volume.drawBounds(volume, minX, minY, minZ, maxX, maxY, maxZ, color)
    local corners = {
        {minX, minY, minZ}, {maxX, minY, minZ}, {maxX, minY, maxZ}, {minX, minY, maxZ},
        {minX, maxY, minZ}, {maxX, maxY, minZ}, {maxX, maxY, maxZ}, {minX, maxY, maxZ}
    }
    for _, p in ipairs(corners) do p[1], p[2], p[3] = localToWorld(volume.root, p[1], p[2], p[3]) end
    for _, edge in ipairs({{1,2},{2,3},{3,4},{4,1},{5,6},{6,7},{7,8},{8,5},{1,5},{2,6},{3,7},{4,8}}) do
        local a, b = corners[edge[1]], corners[edge[2]]
        drawDebugLine(a[1], a[2], a[3], color[1], color[2], color[3], b[1], b[2], b[3], color[1], color[2], color[3])
    end
end

function StackAssist.volume.draw(volume)
    if volume == nil then return end
    StackAssist.volume.drawBounds(volume, volume.minX, volume.floorY, volume.minZ, volume.maxX, volume.maxY, volume.maxZ, {0.15, 0.9, 0.25})
end

function StackAssist.volume.drawSideDetectionZones(volume)
    if volume == nil then return end
    local c, minY, maxY = StackAssist.config, volume.floorY - 0.5, volume.maxY + 3
    local minZ, maxZ = volume.minZ - c.sideTolerance, volume.maxZ + c.sideTolerance
    -- Yellow is the trailer's left-side detection zone; cyan is its right-side zone.
    StackAssist.volume.drawBounds(volume, volume.minX - c.sideReach, minY, minZ, volume.minX + c.sideTolerance, maxY, maxZ, {1.0, 0.8, 0.05})
    StackAssist.volume.drawBounds(volume, volume.maxX - c.sideTolerance, minY, minZ, volume.maxX + c.sideReach, maxY, maxZ, {0.05, 0.8, 1.0})
end
