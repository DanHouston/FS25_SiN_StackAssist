StackAssist = StackAssist or {}
StackAssist.util = StackAssist.util or {}

function StackAssist.util.getRootNode(object)
    if object == nil then return nil end
    local node = object.components ~= nil and object.components[1] ~= nil and object.components[1].node or object.rootNode or object.nodeId
    if node == nil or node == 0 or (entityExists ~= nil and not entityExists(node)) then return nil end
    return node
end

function StackAssist.util.getWorldPosition(object)
    local node = StackAssist.util.getRootNode(object)
    if node == nil then return nil end
    local x, y, z = getWorldTranslation(node)
    if x == nil or y == nil or z == nil then return nil end
    return { x = x, y = y, z = z }
end

-- Cargo roots are not consistently centred: many pallets put the root near
-- their base. Use the physics/scene bounding box when available so lift and
-- vertical-stack tests work from the actual object bounds.
function StackAssist.util.getCargoBounds(object)
    local node = StackAssist.util.getRootNode(object)
    if node ~= nil and getWorldBoundingBox ~= nil then
        local minX, minY, minZ, maxX, maxY, maxZ = getWorldBoundingBox(node)
        if minX ~= nil and maxX ~= nil and maxX > minX and maxY > minY and maxZ > minZ then
            return {
                minX = minX, minY = minY, minZ = minZ,
                maxX = maxX, maxY = maxY, maxZ = maxZ,
                position = { x = (minX + maxX) * 0.5, y = (minY + maxY) * 0.5, z = (minZ + maxZ) * 0.5 },
                size = { x = maxX - minX, y = maxY - minY, z = maxZ - minZ }
            }
        end
    end
    local position, size = StackAssist.util.getWorldPosition(object), StackAssist.util.getDimensions(object)
    if position == nil then return nil end
    -- Pallet roots normally sit at the base, so this fallback is safer than
    -- treating the root as the centre and placing half the pallet below it.
    return {
        minX = position.x - size.x * 0.5, minY = position.y, minZ = position.z - size.z * 0.5,
        maxX = position.x + size.x * 0.5, maxY = position.y + size.y, maxZ = position.z + size.z * 0.5,
        position = { x = position.x, y = position.y + size.y * 0.5, z = position.z }, size = size
    }
end

function StackAssist.util.getDimensions(object)
    -- Pallet.specialization publishes its physical dimensions in object.size;
    -- use those before generic fields so the packing grid stays genuinely snug.
    local size = object.size or {}
    local x = size.width or object.sizeX or (object.spec_bale and object.spec_bale.width) or 1.2
    local y = size.height or object.sizeY or (object.spec_bale and object.spec_bale.diameter) or 1.2
    local z = size.length or object.sizeZ or (object.spec_bale and object.spec_bale.length) or 1.2
    return { x = math.max(x, 0.2), y = math.max(y, 0.2), z = math.max(z, 0.2) }
end

function StackAssist.util.getTrailerDimensions(trailer)
    local volume = StackAssist.volume.ensure(trailer)
    if volume ~= nil then
        return { x = volume.maxX - volume.minX, y = volume.maxY - volume.floorY, z = volume.maxZ - volume.minZ }
    end
    return { x = math.max(trailer.sizeWidth or 2.5, 1), y = math.max(trailer.sizeHeight or 1.6, 0.5), z = math.max(trailer.sizeLength or 7.0, 1) }
end

function StackAssist.util.getLocalPosition(node, position)
    local x, y, z = worldToLocal(node, position.x, position.y, position.z)
    return { x = x, y = y, z = z }
end

function StackAssist.util.isStationary(vehicle)
    if vehicle.getLastSpeed ~= nil then return math.abs(vehicle:getLastSpeed()) < 0.05 end
    return vehicle.lastSpeed == nil or math.abs(vehicle.lastSpeed) < 0.05
end

function StackAssist.util.getMissionObjects()
    local result, seen, mission = {}, {}, g_currentMission
    if mission == nil then return result end
    for _, object in pairs(mission.nodeToObject or {}) do
        if object ~= nil and not seen[object] then seen[object] = true; table.insert(result, object) end
    end
    return result
end

function StackAssist.util.getConnectedVehicles(source, excluded)
    local result, seen = {}, {}
    local function visit(vehicle)
        if vehicle == nil or vehicle == excluded or seen[vehicle] then return end
        seen[vehicle] = true; result[vehicle] = true
        for _, implement in pairs(vehicle.getAttachedImplements and vehicle:getAttachedImplements() or {}) do visit(implement.object or implement) end
    end
    visit(source)
    return result
end

function StackAssist.util.isMountedTo(object, vehicles)
    local parent, visited = object and (object.dynamicMountObject or object.mountObject), {}
    while parent ~= nil and not visited[parent] do
        if vehicles[parent] then return true end
        visited[parent] = true; parent = parent.dynamicMountObject or parent.mountObject or parent.rootVehicle
    end
    local root = object and object.getRootVehicle and object:getRootVehicle() or object and object.rootVehicle
    return root ~= nil and vehicles[root] == true
end

function StackAssist.util.isLikelyCargo(object)
    return object ~= nil and StackAssist.util.getRootNode(object) ~= nil
        and not StackAssist.util.isVehicleObject(object)
        and object.spec_wheels == nil and object.spec_motorized == nil and object.spec_attacherJoints == nil
        and StackAssist.util.isStackableCargo(object)
end

function StackAssist.util.isStackableCargo(object)
    if object == nil then return false end
    if object.isRoundbale ~= nil then return true end
    -- The base-game pallet contract requires all three specializations.  A
    -- generic scene object can have a physics body and dimensions too, but it
    -- must never reserve a slot in the trailer packing grid.
    local specs = object.specializationsByName
    return specs ~= nil and specs.pallet ~= nil and specs.fillUnit ~= nil and specs.tensionBeltObject ~= nil
end

function StackAssist.util.isVehicleObject(object)
    return object ~= nil and ((object.getIsVehicle ~= nil and object:getIsVehicle())
        or object.spec_wheels ~= nil or object.spec_motorized ~= nil or object.spec_attacherJoints ~= nil)
end

function StackAssist.util.isNearVehicleChain(object, vehicles)
    local position = StackAssist.util.getWorldPosition(object)
    if position == nil then return false end
    local maxDistanceSq = StackAssist.config.sourceCaptureDistance * StackAssist.config.sourceCaptureDistance
    for vehicle, _ in pairs(vehicles) do
        local vehiclePosition = StackAssist.util.getWorldPosition(vehicle)
        if vehiclePosition ~= nil then
            local dx, dy, dz = position.x - vehiclePosition.x, position.y - vehiclePosition.y, position.z - vehiclePosition.z
            if dx * dx + dy * dy + dz * dz <= maxDistanceSq then return true end
        end
    end
    return false
end

function StackAssist.util.isSideOfTrailer(trailer, object)
    local root, pos = StackAssist.util.getRootNode(trailer), StackAssist.util.getWorldPosition(object)
    if root == nil or pos == nil then return false end
    local p, volume = StackAssist.util.getLocalPosition(root, pos), StackAssist.volume.ensure(trailer)
    if volume ~= nil then
        local besideLeft = p.x >= volume.maxX - StackAssist.config.sideTolerance and p.x <= volume.maxX + StackAssist.config.sideReach
        local besideRight = p.x <= volume.minX + StackAssist.config.sideTolerance and p.x >= volume.minX - StackAssist.config.sideReach
        return (besideLeft or besideRight) and p.z >= volume.minZ - StackAssist.config.sideTolerance
            and p.z <= volume.maxZ + StackAssist.config.sideTolerance and p.y >= volume.floorY - 0.5 and p.y <= volume.maxY + 3
    end
    local size = StackAssist.util.getTrailerDimensions(trailer)
    return math.abs(p.x) >= size.x * 0.5 - StackAssist.config.sideTolerance and math.abs(p.x) <= size.x * 0.5 + StackAssist.config.sideReach
        and math.abs(p.z) <= size.z * 0.5 + StackAssist.config.sideTolerance and p.y >= -0.5 and p.y <= size.y + 3
end

function StackAssist.util.isVehicleBesideTrailer(trailer, vehicle)
    local root, position, volume = StackAssist.util.getRootNode(trailer), StackAssist.util.getWorldPosition(vehicle), StackAssist.volume.ensure(trailer)
    if root == nil or position == nil or volume == nil then return false end
    local p = StackAssist.util.getLocalPosition(root, position)
    return p.x >= volume.minX - StackAssist.config.sideReach and p.x <= volume.maxX + StackAssist.config.sideReach
        and p.z >= volume.minZ - StackAssist.config.sideTolerance and p.z <= volume.maxZ + StackAssist.config.sideTolerance
end

function StackAssist.util.getTrailerLayout(trailer, volume)
    local spanX, spanZ = volume.maxX - volume.minX, volume.maxZ - volume.minZ
    local widthAxis = spanX <= spanZ and "x" or "z"
    local lengthAxis = widthAxis == "x" and "z" or "x"
    local lengthCenter = lengthAxis == "x" and (volume.minX + volume.maxX) * 0.5 or (volume.minZ + volume.maxZ) * 0.5
    local function axisValue(p) return lengthAxis == "x" and p.x or p.z end
    if trailer.getAttacherVehicle ~= nil then
        local towingVehicle = trailer:getAttacherVehicle()
        local towingPosition = StackAssist.util.getWorldPosition(towingVehicle)
        if towingPosition ~= nil then
            local p = StackAssist.util.getLocalPosition(volume.root, towingPosition)
            return { widthAxis = widthAxis, lengthAxis = lengthAxis, frontSign = axisValue(p) >= lengthCenter and 1 or -1 }
        end
    end
    local joints = trailer.spec_attacherJoints and trailer.spec_attacherJoints.attacherJoints or {}
    local strongestZ = nil
    for _, joint in ipairs(joints) do
        local node = joint.jointTransform or joint.jointNode or joint.node
        if node ~= nil and node ~= 0 and (entityExists == nil or entityExists(node)) then
            local x, _, z = localToLocal(node, volume.root, 0, 0, 0)
            local value = lengthAxis == "x" and x or z
            if strongestZ == nil or math.abs(value) > math.abs(strongestZ) then strongestZ = value end
        end
    end
    -- The attacher joint is at the trailer front. Fall back to the conventional
    -- FS trailer orientation when a mod does not expose either relationship.
    return { widthAxis = widthAxis, lengthAxis = lengthAxis, frontSign = strongestZ ~= nil and (strongestZ >= lengthCenter and 1 or -1) or 1 }
end

function StackAssist.util.unmount(object)
    if object.mountObject ~= nil and object.mountObject.removeMountedObject ~= nil then object.mountObject:removeMountedObject(object, true) end
    if object.dynamicMountObject ~= nil and object.dynamicMountObject.removeDynamicMountedObject ~= nil then object.dynamicMountObject:removeDynamicMountedObject(object, true) end
    -- Pallet forks can use either mount type. Calling only unmountDynamic(true)
    -- leaves kinematic mounts owned by the fork, which snaps cargo back.
    if object.dynamicMountType == MountableObject.MOUNT_TYPE_KINEMATIC and object.unmountKinematic ~= nil then
        object:unmountKinematic()
    elseif object.dynamicMountType == MountableObject.MOUNT_TYPE_DYNAMIC and object.unmountDynamic ~= nil then
        object:unmountDynamic()
    elseif object.unmountDynamic ~= nil then
        object:unmountDynamic(true)
    end
end
